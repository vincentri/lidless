import AppKit
import LidlessCore
import UserNotifications

enum Mode: String, CaseIterable, Identifiable {
    case off = "Off", auto = "Auto", on = "On"
    var id: String { rawValue }
}

/// Holds the helper socket open while we want the Mac awake.
/// Connection closed (quit, crash, `disconnect`) = helper restores sleep.
@MainActor
final class HelperClient {
    private var fd: Int32 = -1
    private var source: DispatchSourceRead?
    private var lines = LineBuffer()
    var onEvent: (HelperEvent) -> Void = { _ in }
    var onDisconnect: () -> Void = {}
    var connected: Bool { fd >= 0 }

    func connect(batteryMin: Int) -> Bool {
        guard !connected else { hold(batteryMin: batteryMin); return true }
        let s = socket(AF_UNIX, SOCK_STREAM, 0)
        guard s >= 0 else { return false }
        var addr = unixAddress(Lidless.socketPath)
        let ok = withUnsafePointer(to: &addr) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { Darwin.connect(s, $0, socklen_t(MemoryLayout<sockaddr_un>.size)) }
        }
        guard ok == 0 else { close(s); return false }
        var on: Int32 = 1
        setsockopt(s, SOL_SOCKET, SO_NOSIGPIPE, &on, socklen_t(MemoryLayout<Int32>.size))
        fd = s
        let src = DispatchSource.makeReadSource(fileDescriptor: s, queue: .main)
        src.setEventHandler { [weak self] in MainActor.assumeIsolated { self?.readAvailable() } }
        src.setCancelHandler { close(s) }
        src.resume()
        source = src
        hold(batteryMin: batteryMin)
        return true
    }

    func hold(batteryMin: Int) {
        guard connected else { return }
        let data = encodeLine(ClientMessage(batteryMin: batteryMin))
        let n = data.withUnsafeBytes { write(fd, $0.baseAddress, $0.count) }
        if n < 0 { disconnect() }
    }

    func disconnect() {
        guard connected else { return }
        source?.cancel()
        source = nil
        fd = -1
        lines = LineBuffer()
        onDisconnect()
    }

    private func readAvailable() {
        var buf = [UInt8](repeating: 0, count: 1024)
        let n = read(fd, &buf, buf.count)
        if n <= 0 { disconnect(); return }
        for line in lines.append(Data(buf[0..<n])) {
            if let e = try? JSONDecoder().decode(HelperEvent.self, from: line) { onEvent(e) }
        }
    }
}

@MainActor
final class Model: ObservableObject {
    static let graceSeconds: TimeInterval = 60
    private let defaults = UserDefaults.standard

    @Published var mode: Mode { didSet { defaults.set(mode.rawValue, forKey: "mode"); refresh() } }
    @Published var watched: Set<String> { didSet { defaults.set(Array(watched), forKey: "watched"); refresh() } }
    @Published var batteryMin: Int { didSet { defaults.set(batteryMin, forKey: "batteryMin"); helper.hold(batteryMin: batteryMin) } }
    @Published var launchAtLogin: Bool { didSet { LoginItem.set(launchAtLogin) } }

    @Published private(set) var wantsAwake = false
    @Published private(set) var connected = false
    @Published private(set) var awake = false
    @Published private(set) var guardReason: GuardReason?
    @Published var updateStatus = ""
    @Published private(set) var availableVersion: String?

    private let helper = HelperClient()
    private var graceUntil: Date?
    private var timers: [Timer] = []

    init() {
        mode = Mode(rawValue: defaults.string(forKey: "mode") ?? "") ?? .auto
        watched = Set(defaults.stringArray(forKey: "watched") ?? [])
        batteryMin = defaults.object(forKey: "batteryMin") as? Int ?? 10
        launchAtLogin = LoginItem.isEnabled

        helper.onEvent = { [weak self] e in self?.apply(e) }
        helper.onDisconnect = { [weak self] in
            self?.connected = false
            self?.awake = false
        }

        let ws = NSWorkspace.shared.notificationCenter
        for name in [NSWorkspace.didLaunchApplicationNotification, NSWorkspace.didTerminateApplicationNotification] {
            ws.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.refresh() }
            }
        }
        // Reconnect if the helper restarted, and expire the grace period.
        timers.append(Timer.scheduledTimer(withTimeInterval: 5, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.refresh() }
        })
        timers.append(Timer.scheduledTimer(withTimeInterval: 24 * 3600, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.checkForUpdates(manual: false) }
        })
        UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) { _, _ in }
        refresh()
        checkForUpdates(manual: false)
    }

    var watchedRunning: Bool {
        NSWorkspace.shared.runningApplications.contains { watched.contains($0.bundleIdentifier ?? "") }
    }

    func refresh() {
        let want: Bool
        switch mode {
        case .off: want = false; graceUntil = nil
        case .on: want = true; graceUntil = nil
        case .auto:
            if watchedRunning {
                graceUntil = nil
                want = true
            } else if wantsAwake, graceUntil == nil {
                graceUntil = Date().addingTimeInterval(Self.graceSeconds) // last app quit: wait before sleeping
                want = true
            } else {
                want = (graceUntil ?? .distantPast) > Date()
            }
        }
        wantsAwake = want
        if want {
            connected = helper.connect(batteryMin: batteryMin)
        } else {
            helper.disconnect()
            guardReason = nil
        }
    }

    private func apply(_ e: HelperEvent) {
        awake = e.awake
        if let r = e.reason, guardReason != r { notify(r) }
        guardReason = e.reason
    }

    private func notify(_ r: GuardReason) {
        let c = UNMutableNotificationContent()
        c.title = "Lidless: sleep restored"
        c.body = r == .battery ? "Battery at or below \(batteryMin)%." : "Mac is too hot."
        UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: "guard", content: c, trigger: nil))
    }

    var statusText: String {
        if !wantsAwake { return mode == .off ? "Off" : "Idle: no watched app running" }
        if !connected { return "Helper not running. Reinstall Lidless." }
        if let r = guardReason { return r == .battery ? "Paused: battery low" : "Paused: Mac too hot" }
        if let g = graceUntil { return "Awake (grace until \(g.formatted(date: .omitted, time: .shortened)))" }
        return awake ? "Keeping Mac awake" : "Waiting for helper…"
    }

    var iconName: String {
        if mode == .off { return "moon.zzz" }
        if wantsAwake && (!connected || guardReason != nil) { return "exclamationmark.triangle.fill" }
        return awake ? "cup.and.saucer.fill" : "cup.and.saucer"
    }

    // MARK: Updates / uninstall

    func checkForUpdates(manual: Bool) {
        if manual { updateStatus = "Checking…" }
        Task {
            do {
                let latest = try await Updater.latestVersion()
                if isNewer(latest, than: Updater.currentVersion) {
                    availableVersion = latest
                    updateStatus = "Update available: \(latest)"
                } else {
                    availableVersion = nil
                    updateStatus = "Up to date (\(Updater.currentVersion))"
                }
            } catch {
                if manual { updateStatus = "Check failed: \(error.localizedDescription)" }
            }
        }
    }

    func installUpdate() {
        updateStatus = "Installing…"
        Task {
            if await Admin.run(Updater.installCommand) {
                Updater.relaunch()
            } else {
                updateStatus = "Update cancelled or failed"
            }
        }
    }

    func uninstall() {
        Task {
            if await Admin.run(Updater.uninstallCommand) { NSApp.terminate(nil) }
        }
    }
}
