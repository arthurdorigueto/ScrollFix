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

    private var names: [String: String] = [:]

    func name(_ key: String) -> String {
        if let cached = names[key] { return cached }
        let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: key)
        let name = url?.deletingPathExtension().lastPathComponent ?? key
        names[key] = name
        return name
    }

    var addable: [(key: String, name: String)] {
        NSWorkspace.shared.runningApplications
            .filter { $0.activationPolicy == .regular }
            .compactMap { a in a.bundleIdentifier.map { ($0, a.localizedName ?? $0) } }
            .filter { config.apps[$0.0] == nil && $0.0 != Bundle.main.bundleIdentifier }
            .sorted { $0.1.localizedCompare($1.1) == .orderedAscending }
    }

    // Saved order first; apps not in it yet go to the end, by name.
    var orderedKeys: [String] {
        let saved = (config.order ?? []).filter { config.apps[$0] != nil }
        let rest = config.apps.keys.filter { !saved.contains($0) }.sorted { name($0) < name($1) }
        return saved + rest
    }

    func move(_ key: String, to index: Int) {
        var keys = orderedKeys.filter { $0 != key }
        keys.insert(key, at: index)
        config.order = keys
    }

    func binding(_ key: String) -> Binding<Profile> {
        Binding(get: { self.config.apps[key] ?? self.config.fallback },
                set: { self.config.apps[key] = $0 })
    }

    func openFile() { app.openConfig() }
}

// A bordered number box that shows the I-beam as soon as the pointer is over it.
private struct NumberField: View {
    @Binding var value: Double
    @Environment(\.isEnabled) private var isEnabled

    var body: some View {
        TextField("", value: $value, format: .number)
            .textFieldStyle(.roundedBorder)
            .frame(width: 56)
            // Set on every pointer move so the cursor never lags behind.
            .onContinuousHover { phase in
                if case .active = phase, isEnabled { NSCursor.iBeam.set() } else { NSCursor.arrow.set() }
            }
    }
}

private struct ProfileRow: View {
    let title: String
    @Binding var profile: Profile
    var remove: (() -> Void)?
    var drag: ((CGFloat) -> Void)?
    var drop: (() -> Void)?

    private var smooth: Binding<Double> {
        Binding(get: { profile.smoothMs ?? 0 }, set: { profile.smoothMs = max(0, $0) })
    }

    var body: some View {
        HStack(spacing: 10) {
            // Only the handle and the name drag the row, so clicks on fields are immediate.
            HStack(spacing: 10) {
                Image(systemName: "line.3.horizontal")
                    .foregroundStyle(.tertiary)
                    .frame(width: 16)
                    .opacity(drag == nil ? 0 : 1)
                Text(title).lineLimit(1).frame(width: 150, alignment: .leading)
            }
            .frame(maxHeight: .infinity)
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 2, coordinateSpace: .global)
                .onChanged { drag?($0.translation.height) }
                .onEnded { _ in drop?() })
            NumberField(value: Binding(get: { profile.amount }, set: { profile.amount = max(1, $0) }))
            Stepper("", value: $profile.amount, in: 1...2000, step: profile.unit == "px" ? 5 : 1).labelsHidden()
            Picker("", selection: Binding(get: { profile.unit }, set: { unit in
                guard unit != profile.unit else { return }
                profile.unit = unit
                profile.amount = unit == "px" ? 60 : 3
            })) {
                Text("px").tag("px")
                Text("lines").tag("lines")
            }.labelsHidden().frame(width: 80)
            HStack(spacing: 10) {
                NumberField(value: smooth)
                Stepper("", value: smooth, in: 0...1000, step: 10).labelsHidden()
            }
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
    @State private var dragged: (key: String, start: Int, translation: CGFloat)?
    private let rowHeight: CGFloat = 32

    // Rows swap places as the dragged one passes over them.
    private func drag(_ key: String, _ translation: CGFloat) {
        let keys = model.orderedKeys
        guard let index = keys.firstIndex(of: key) else { return }
        let start = dragged?.key == key ? dragged!.start : index
        let target = min(max(start + Int((translation / rowHeight).rounded()), 0), keys.count - 1)
        dragged = (key, start, translation)
        if target != index { model.move(key, to: target) }
    }

    // Keeps the dragged row under the pointer.
    private func offset(_ key: String) -> CGFloat {
        guard let dragged, dragged.key == key, let index = model.orderedKeys.firstIndex(of: key) else { return 0 }
        return dragged.translation - CGFloat(index - dragged.start) * rowHeight
    }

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
                Color.clear.frame(width: 16, height: 1)
                Text("App").frame(width: 150, alignment: .leading)
                Text("Per notch").frame(width: 170, alignment: .leading)
                Text("Smooth (ms)").frame(width: 105, alignment: .leading)
                Text("Invert")
            }.font(.caption).foregroundStyle(.secondary)
            // A plain stack on purpose: List delays clicks on text fields.
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    ProfileRow(title: "Other apps", profile: $model.config.fallback)
                        .frame(height: rowHeight)
                    ForEach(model.orderedKeys, id: \.self) { key in
                        ProfileRow(title: model.name(key), profile: model.binding(key),
                                   remove: { model.config.apps[key] = nil },
                                   drag: { drag(key, $0) },
                                   drop: { dragged = nil })
                            .frame(height: rowHeight)
                            .offset(y: offset(key))
                            .zIndex(dragged?.key == key ? 1 : 0)
                            .opacity(dragged?.key == key ? 0.7 : 1)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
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
