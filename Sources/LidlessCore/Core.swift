import Foundation

public enum Lidless {
    public static let socketPath = "/var/run/lidless.sock"
    public static let maxLine = 4096
}

/// Why the helper refused to keep the Mac awake while a client was holding.
public enum GuardReason: String, Codable, Sendable {
    case battery, thermal
}

/// App -> helper. Sending `hold` and keeping the connection open = stay awake.
/// Closing the connection (quit, crash) = sleep restored.
public struct ClientMessage: Codable, Equatable, Sendable {
    public var cmd: String
    public var batteryMin: Int

    public init(cmd: String = "hold", batteryMin: Int) {
        self.cmd = cmd
        self.batteryMin = batteryMin
    }
}

/// Helper -> app. Sent on connect and on every change.
public struct HelperEvent: Codable, Equatable, Sendable {
    public var event: String
    public var awake: Bool
    public var reason: GuardReason?

    public init(awake: Bool, reason: GuardReason?) {
        self.event = "state"
        self.awake = awake
        self.reason = reason
    }
}

public struct PowerInputs: Equatable, Sendable {
    public var holding: Bool
    public var onBattery: Bool
    public var batteryPercent: Int?
    /// 0 disables the battery guard.
    public var batteryMin: Int
    public var thermal: ProcessInfo.ThermalState

    public init(holding: Bool, onBattery: Bool, batteryPercent: Int?, batteryMin: Int, thermal: ProcessInfo.ThermalState) {
        self.holding = holding
        self.onBattery = onBattery
        self.batteryPercent = batteryPercent
        self.batteryMin = batteryMin
        self.thermal = thermal
    }
}

/// The one decision that matters: a wrong answer here cooks a Mac in a bag.
/// Thermal guard always wins and cannot be disabled.
public func decide(_ i: PowerInputs) -> (awake: Bool, reason: GuardReason?) {
    guard i.holding else { return (false, nil) }
    if i.thermal == .serious || i.thermal == .critical { return (false, .thermal) }
    if i.batteryMin > 0, i.onBattery, let pct = i.batteryPercent, pct <= i.batteryMin {
        return (false, .battery)
    }
    return (true, nil)
}

/// Splits a byte stream into newline-terminated lines. Drops oversized lines.
public struct LineBuffer: Sendable {
    private var buf = Data()
    public init() {}

    public mutating func append(_ data: Data) -> [Data] {
        buf.append(data)
        var lines: [Data] = []
        while let nl = buf.firstIndex(of: 0x0A) {
            lines.append(buf[buf.startIndex..<nl])
            buf = Data(buf[buf.index(after: nl)...])
        }
        if buf.count > Lidless.maxLine { buf.removeAll() }
        return lines
    }
}

public func encodeLine<T: Encodable>(_ value: T) -> Data {
    var d = (try? JSONEncoder().encode(value)) ?? Data()
    d.append(0x0A)
    return d
}

/// `sockaddr_un` for a path. Shared by helper (bind) and app (connect).
public func unixAddress(_ path: String) -> sockaddr_un {
    var addr = sockaddr_un()
    addr.sun_family = sa_family_t(AF_UNIX)
    withUnsafeMutableBytes(of: &addr.sun_path) { raw in
        let bytes = Array(path.utf8.prefix(raw.count - 1))
        raw.copyBytes(from: bytes)
        raw[bytes.count] = 0
    }
    return addr
}

/// Dotted version compare: "1.2.10" > "1.2.9". Leading "v" ignored.
public func isNewer(_ remote: String, than local: String) -> Bool {
    func parts(_ s: String) -> [Int] {
        s.trimmingCharacters(in: CharacterSet(charactersIn: "v")).split(separator: ".").map { Int($0.prefix { $0.isNumber }) ?? 0 }
    }
    let r = parts(remote), l = parts(local)
    for i in 0..<max(r.count, l.count) {
        let a = i < r.count ? r[i] : 0, b = i < l.count ? l[i] : 0
        if a != b { return a > b }
    }
    return false
}
