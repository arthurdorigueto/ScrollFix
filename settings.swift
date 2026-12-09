import Cocoa
import ServiceManagement
import SwiftUI

// Settings window. Every change is saved to config.json right away.
final class SettingsModel: ObservableObject {
    private let app: App
    @Published var config: Config { didSet { app.store.save(config) } }
    @Published var enabled: Bool { didSet { app.enabled = enabled } }
    @Published var atLogin = SMAppService.mainApp.status == .enabled
    @Published var warning: String?

    init(app: App) {
        self.app = app
        config = app.store.config
        enabled = app.enabled
        refresh()
    }

    // Rereads the file (it may have been edited in VS Code) and the permission state.
    func refresh() {
        app.store.reload()
        config = app.store.config
        atLogin = SMAppService.mainApp.status == .enabled
        if app.tap == nil { warning = "Allow ScrollFix in Privacy & Security → Accessibility" }
        else if !app.wheel.ok { warning = "Allow ScrollFix in Privacy & Security → Input Monitoring" }
        else { warning = nil }
    }

    func setAtLogin(_ on: Bool) {
        do { try on ? SMAppService.mainApp.register() : SMAppService.mainApp.unregister() }
        catch { NSLog("ScrollFix: launch at login: \(error)") }
        atLogin = SMAppService.mainApp.status == .enabled
    }

    func name(_ key: String) -> String {
        guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: key) else { return key }
        return url.deletingPathExtension().lastPathComponent
    }

    var addable: [(key: String, name: String)] {
        NSWorkspace.shared.runningApplications
            .filter { $0.activationPolicy == .regular }
            .compactMap { a in a.bundleIdentifier.map { ($0, a.localizedName ?? $0) } }
            .filter { config.apps[$0.0] == nil && $0.0 != Bundle.main.bundleIdentifier }
            .sorted { $0.1.localizedCompare($1.1) == .orderedAscending }
    }

    func binding(_ key: String) -> Binding<Profile> {
        Binding(get: { self.config.apps[key] ?? self.config.fallback },
                set: { self.config.apps[key] = $0 })
    }

    func openFile() { app.openConfig() }
}

private struct ProfileRow: View {
    let title: String
    @Binding var profile: Profile
    var remove: (() -> Void)?

    var body: some View {
        HStack(spacing: 10) {
            Text(title).lineLimit(1).frame(width: 150, alignment: .leading)
            TextField("", value: Binding(get: { profile.amount }, set: { profile.amount = max(1, $0) }), format: .number)
                .frame(width: 50)
            Stepper("", value: $profile.amount, in: 1...2000, step: profile.unit == "px" ? 5 : 1).labelsHidden()
            Picker("", selection: Binding(get: { profile.unit }, set: { unit in
                guard unit != profile.unit else { return }
                profile.unit = unit
                profile.amount = unit == "px" ? 60 : 3
            })) {
                Text("px").tag("px")
                Text("lines").tag("lines")
            }.labelsHidden().frame(width: 80)
            TextField("", value: Binding(get: { profile.smoothMs ?? 0 }, set: { profile.smoothMs = max(0, $0) }), format: .number)
                .frame(width: 50)
                .disabled(profile.unit != "px")
            Toggle("", isOn: Binding(get: { profile.invert ?? false }, set: { profile.invert = $0 }))
                .labelsHidden().frame(width: 50)
            Button { remove?() } label: { Image(systemName: "trash") }
                .buttonStyle(.borderless)
                .opacity(remove == nil ? 0 : 1)
                .disabled(remove == nil)
        }
    }
}

struct SettingsView: View {
    @ObservedObject var model: SettingsModel

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if let warning = model.warning {
                Label(warning, systemImage: "exclamationmark.triangle.fill").foregroundStyle(.orange)
            }
            HStack(spacing: 20) {
                Toggle("Enabled", isOn: $model.enabled)
                Toggle("Launch at login", isOn: Binding(get: { model.atLogin }, set: { model.setAtLogin($0) }))
                Spacer()
                Stepper("Shift: \(model.config.shiftMultiplier.formatted())× faster",
                        value: $model.config.shiftMultiplier, in: 1...20, step: 0.5)
            }
            Divider()
            HStack(spacing: 10) {
                Text("App").frame(width: 150, alignment: .leading)
                Text("Per notch").frame(width: 164, alignment: .leading)
                Text("Smooth (ms)").frame(width: 70, alignment: .leading)
                Text("Invert")
            }.font(.caption).foregroundStyle(.secondary)
            ScrollView {
                VStack(alignment: .leading, spacing: 6) {
                    ProfileRow(title: "Other apps", profile: $model.config.fallback)
                    ForEach(model.config.apps.keys.sorted { model.name($0) < model.name($1) }, id: \.self) { key in
                        ProfileRow(title: model.name(key), profile: model.binding(key)) { model.config.apps[key] = nil }
                    }
                }.padding(.trailing, 12)
            }
            Divider()
            HStack {
                Menu("Add running app") {
                    ForEach(model.addable, id: \.key) { item in
                        Button(item.name) { model.config.apps[item.key] = model.config.fallback }
                    }
                }.fixedSize()
                Spacer()
                Button("Open JSON in VS Code") { model.openFile() }
                Button("Quit ScrollFix") { NSApp.terminate(nil) }
            }
        }
        .padding(16)
        .frame(width: 600, height: 420)
    }
}
