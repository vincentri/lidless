import AppKit

enum Updater {
    static let repo = "vincentri/lidless"
    static let installURL = "https://github.com/\(repo)/releases/latest/download/install.sh"

    static var currentVersion: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0.0.0"
    }

    static func latestVersion() async throws -> String {
        struct Release: Decodable { let tag_name: String }
        var req = URLRequest(url: URL(string: "https://api.github.com/repos/\(repo)/releases/latest")!)
        req.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        let (data, _) = try await URLSession.shared.data(for: req)
        return try JSONDecoder().decode(Release.self, from: data).tag_name
    }

    // Same script as the README one-liner; it verifies SHA256SUMS before installing.
    static var installCommand: String {
        "export LIDLESS_USER=\(Admin.quote(NSUserName())) LIDLESS_FROM_APP=1; /usr/bin/curl -fsSL \(installURL) | /bin/bash"
    }

    static var uninstallCommand: String {
        let script = Bundle.main.bundlePath + "/Contents/Resources/install.sh"
        return "export LIDLESS_USER=\(Admin.quote(NSUserName())) LIDLESS_FROM_APP=1; /bin/bash \(Admin.quote(script)) --uninstall"
    }

    static func relaunch() {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/bin/sh")
        p.arguments = ["-c", "sleep 1; /usr/bin/open /Applications/Lidless.app"]
        try? p.run()
        NSApp.terminate(nil)
    }
}

enum Admin {
    static func quote(_ s: String) -> String { "'" + s.replacingOccurrences(of: "'", with: "'\\''") + "'" }

    /// Runs a shell command as root via the standard macOS password prompt.
    static func run(_ command: String) async -> Bool {
        let escaped = command.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"")
        return await Task.detached {
            let p = Process()
            p.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
            p.arguments = ["-e", "do shell script \"\(escaped)\" with administrator privileges"]
            do { try p.run() } catch { return false }
            p.waitUntilExit()
            return p.terminationStatus == 0
        }.value
    }
}

/// Per-user LaunchAgent. ponytail: plain plist instead of SMAppService, which is unreliable for unsigned apps.
enum LoginItem {
    static let url = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent("Library/LaunchAgents/io.github.vincentri.lidless.plist")

    static var isEnabled: Bool { FileManager.default.fileExists(atPath: url.path) }

    static func set(_ on: Bool) {
        guard on else { try? FileManager.default.removeItem(at: url); return }
        let plist: [String: Any] = [
            "Label": "io.github.vincentri.lidless",
            "ProgramArguments": ["/Applications/Lidless.app/Contents/MacOS/Lidless"],
            "RunAtLoad": true,
            "ProcessType": "Interactive",
        ]
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? PropertyListSerialization.data(fromPropertyList: plist, format: .xml, options: 0).write(to: url)
    }
}

struct InstalledApp: Identifiable, Hashable {
    let id: String // bundle ID
    let name: String
    let path: String

    static func all() -> [InstalledApp] {
        let fm = FileManager.default
        let dirs = ["/Applications", "/Applications/Utilities", "/System/Applications",
                    fm.homeDirectoryForCurrentUser.appendingPathComponent("Applications").path]
        var found: [String: InstalledApp] = [:]
        for dir in dirs {
            for item in (try? fm.contentsOfDirectory(atPath: dir)) ?? [] where item.hasSuffix(".app") {
                let path = dir + "/" + item
                guard let id = Bundle(path: path)?.bundleIdentifier else { continue }
                found[id] = InstalledApp(id: id, name: String(item.dropLast(4)), path: path)
            }
        }
        for app in NSWorkspace.shared.runningApplications where app.activationPolicy == .regular {
            guard let id = app.bundleIdentifier, found[id] == nil, let url = app.bundleURL else { continue }
            found[id] = InstalledApp(id: id, name: app.localizedName ?? id, path: url.path)
        }
        return found.values.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }
}
