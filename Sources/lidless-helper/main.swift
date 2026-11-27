// Root LaunchDaemon. The only process that touches `pmset`.
// Stays awake only while an allowed client holds a socket connection open.
import Foundation
import IOKit.ps
import LidlessCore

setvbuf(stdout, nil, _IOLBF, 0)
func log(_ s: String) { print("lidless-helper: \(s)") }

guard getuid() == 0 else { log("must run as root"); exit(1) }

// --uid N: the only non-root user allowed to connect (written by install.sh).
let args = CommandLine.arguments
guard let i = args.firstIndex(of: "--uid"), i + 1 < args.count, let allowedUID = uid_t(args[i + 1]) else {
    log("usage: lidless-helper --uid <uid>"); exit(1)
}

final class Client {
    let fd: Int32
    let source: DispatchSourceRead
    var lines = LineBuffer()
    var holding = false
    var batteryMin = 10
    init(fd: Int32, source: DispatchSourceRead) { self.fd = fd; self.source = source }
}

var clients: [Int32: Client] = [:]
var applied: Bool? = nil
var lastState: (awake: Bool, reason: GuardReason?) = (false, nil)

func pmset(_ disable: Bool) {
    guard applied != disable else { return }
    let p = Process()
    p.executableURL = URL(fileURLWithPath: "/usr/bin/pmset")
    p.arguments = ["-a", "disablesleep", disable ? "1" : "0"]
    do { try p.run(); p.waitUntilExit() } catch { log("pmset failed: \(error)"); return }
    if p.terminationStatus == 0 { applied = disable; log("disablesleep \(disable ? 1 : 0)") }
}

func battery() -> (onBattery: Bool, percent: Int?) {
    guard let info = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
          let list = IOPSCopyPowerSourcesList(info)?.takeRetainedValue() as? [CFTypeRef] else { return (false, nil) }
    for ps in list {
        guard let d = IOPSGetPowerSourceDescription(info, ps)?.takeUnretainedValue() as? [String: Any],
              d[kIOPSTypeKey] as? String == kIOPSInternalBatteryType else { continue }
        let onBattery = d[kIOPSPowerSourceStateKey] as? String == kIOPSBatteryPowerValue
        if let cur = d[kIOPSCurrentCapacityKey] as? Int, let max = d[kIOPSMaxCapacityKey] as? Int, max > 0 {
            return (onBattery, cur * 100 / max)
        }
        return (onBattery, nil)
    }
    return (false, nil) // desktop Mac: no battery guard
}

func send(_ c: Client, _ e: HelperEvent) {
    let data = encodeLine(e)
    _ = data.withUnsafeBytes { write(c.fd, $0.baseAddress, $0.count) }
}

func evaluate() {
    let holders = clients.values.filter(\.holding)
    let b = battery()
    // Strictest threshold among holders wins.
    let minPct = holders.map(\.batteryMin).max() ?? 0
    let state = decide(PowerInputs(holding: !holders.isEmpty, onBattery: b.onBattery, batteryPercent: b.percent,
                                   batteryMin: minPct, thermal: ProcessInfo.processInfo.thermalState))
    pmset(state.awake)
    if state.awake != lastState.awake || state.reason != lastState.reason {
        if let r = state.reason { log("guard tripped: \(r.rawValue)") }
        lastState = state
        clients.values.forEach { send($0, HelperEvent(awake: state.awake, reason: state.reason)) }
    }
}

func drop(_ c: Client) {
    c.source.cancel()
    clients[c.fd] = nil
    evaluate()
}

func handle(_ c: Client, _ line: Data) {
    guard let msg = try? JSONDecoder().decode(ClientMessage.self, from: line), msg.cmd == "hold" else { return }
    c.holding = true
    c.batteryMin = min(max(msg.batteryMin, 0), 100)
    evaluate()
    send(c, HelperEvent(awake: lastState.awake, reason: lastState.reason))
}

// Socket setup
unlink(Lidless.socketPath)
let listenFD = socket(AF_UNIX, SOCK_STREAM, 0)
var addr = unixAddress(Lidless.socketPath)
let bound = withUnsafePointer(to: &addr) {
    $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { bind(listenFD, $0, socklen_t(MemoryLayout<sockaddr_un>.size)) }
}
guard listenFD >= 0, bound == 0, chown(Lidless.socketPath, allowedUID, 0) == 0, chmod(Lidless.socketPath, 0o600) == 0,
      listen(listenFD, 4) == 0 else {
    log("socket setup failed: \(String(cString: strerror(errno)))"); exit(1)
}

// Never start (or restart after a crash) with sleep disabled.
pmset(false)
applied = false

let accept = DispatchSource.makeReadSource(fileDescriptor: listenFD, queue: .main)
accept.setEventHandler {
    let fd = Darwin.accept(listenFD, nil, nil)
    guard fd >= 0 else { return }
    var uid: uid_t = 0, gid: gid_t = 0
    guard getpeereid(fd, &uid, &gid) == 0, uid == allowedUID || uid == 0 else { close(fd); return }
    var on: Int32 = 1
    setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &on, socklen_t(MemoryLayout<Int32>.size))
    let src = DispatchSource.makeReadSource(fileDescriptor: fd, queue: .main)
    let c = Client(fd: fd, source: src)
    clients[fd] = c
    src.setEventHandler {
        var buf = [UInt8](repeating: 0, count: 1024)
        let n = read(fd, &buf, buf.count)
        if n <= 0 { drop(c); return }
        c.lines.append(Data(buf[0..<n])).forEach { handle(c, $0) }
    }
    src.setCancelHandler { close(fd) }
    src.resume()
}
accept.resume()

// Re-check battery/thermal regularly; thermal changes also push immediately.
let timer = DispatchSource.makeTimerSource(queue: .main)
timer.schedule(deadline: .now() + 30, repeating: 30)
timer.setEventHandler { evaluate() }
timer.resume()
NotificationCenter.default.addObserver(forName: ProcessInfo.thermalStateDidChangeNotification, object: nil, queue: .main) { _ in
    evaluate()
}

// launchctl bootout / uninstall sends SIGTERM: restore sleep before exiting.
var signalSources: [DispatchSourceSignal] = []
for sig in [SIGTERM, SIGINT] {
    signal(sig, SIG_IGN)
    let s = DispatchSource.makeSignalSource(signal: sig, queue: .main)
    s.setEventHandler { pmset(false); unlink(Lidless.socketPath); log("exit"); exit(0) }
    s.resume()
    signalSources.append(s)
}

log("listening on \(Lidless.socketPath) for uid \(allowedUID)")
dispatchMain()
