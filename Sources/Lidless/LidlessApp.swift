import SwiftUI

@main
struct LidlessApp: App {
    @StateObject private var model = Model()

    var body: some Scene {
        MenuBarExtra {
            MenuContent().environmentObject(model)
        } label: {
            Image(systemName: model.iconName)
        }
        Window("Lidless Settings", id: "settings") {
            SettingsView().environmentObject(model)
        }
        .windowResizability(.contentSize)
    }
}

struct MenuContent: View {
    @EnvironmentObject var model: Model
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        Text(model.statusText)
        Divider()
        Picker("Mode", selection: $model.mode) {
            ForEach(Mode.allCases) { Text($0.rawValue).tag($0) }
        }
        .pickerStyle(.inline)
        Divider()
        Button("Settings…") {
            openWindow(id: "settings")
            NSApp.activate(ignoringOtherApps: true)
        }
        .keyboardShortcut(",")
        if let v = model.availableVersion {
            Button("Update to \(v)…") { model.installUpdate() }
        }
        Button("Uninstall…") {
            NSApp.activate(ignoringOtherApps: true)
            let a = NSAlert()
            a.messageText = "Uninstall Lidless?"
            a.informativeText = "Restores normal sleep and removes the app, helper and login item."
            a.addButton(withTitle: "Uninstall")
            a.addButton(withTitle: "Cancel")
            if a.runModal() == .alertFirstButtonReturn { model.uninstall() }
        }
        Button("Quit Lidless") { NSApp.terminate(nil) }.keyboardShortcut("q")
    }
}

struct SettingsView: View {
    @EnvironmentObject var model: Model
    @State private var apps: [InstalledApp] = []
    @State private var search = ""
    @State private var confirmUninstall = false

    var filtered: [InstalledApp] {
        let list = search.isEmpty ? apps : apps.filter { $0.name.localizedCaseInsensitiveContains(search) }
        // Watched apps first.
        return list.filter { model.watched.contains($0.id) } + list.filter { !model.watched.contains($0.id) }
    }

    var body: some View {
        Form {
            Section("Auto mode: stay awake while any of these apps is running") {
                TextField("Search apps", text: $search)
                List(filtered) { app in
                    Toggle(isOn: Binding(
                        get: { model.watched.contains(app.id) },
                        set: { on in if on { model.watched.insert(app.id) } else { model.watched.remove(app.id) } }
                    )) {
                        HStack {
                            Image(nsImage: NSWorkspace.shared.icon(forFile: app.path)).resizable().frame(width: 16, height: 16)
                            Text(app.name)
                        }
                    }
                }
                .frame(height: 220)
            }
            Section("Safety") {
                Stepper(value: $model.batteryMin, in: 0...50, step: 5) {
                    Text(model.batteryMin == 0 ? "Battery guard: off" : "Restore sleep on battery at \(model.batteryMin)%")
                }
                Text("Sleep is always restored if the Mac gets too hot, or if Lidless quits or crashes.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Section("General") {
                Toggle("Launch at login", isOn: $model.launchAtLogin)
                HStack {
                    Button("Check for Updates") { model.checkForUpdates(manual: true) }
                    if model.availableVersion != nil {
                        Button("Install Update") { model.installUpdate() }
                    }
                    Text(model.updateStatus).foregroundStyle(.secondary)
                }
                Text("Version \(Updater.currentVersion)").font(.caption).foregroundStyle(.secondary)
                Button("Uninstall Lidless…", role: .destructive) { confirmUninstall = true }
            }
        }
        .formStyle(.grouped)
        .frame(width: 460)
        .onAppear { apps = InstalledApp.all() }
        .confirmationDialog("Uninstall Lidless?", isPresented: $confirmUninstall) {
            Button("Uninstall", role: .destructive) { model.uninstall() }
        } message: {
            Text("Restores normal sleep and removes the app, helper and login item.")
        }
    }
}
