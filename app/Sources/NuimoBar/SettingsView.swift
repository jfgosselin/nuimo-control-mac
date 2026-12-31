import AppKit
import SwiftUI

/// Colours and type after Logi Options+.
enum Style {
    static let accent = Color(red: 0.35, green: 0.89, blue: 0.80)
    static let background = Color(white: 0.098)
    static let panel = Color(white: 0.135)

    static func font(_ size: CGFloat, _ weight: Font.Weight = .regular) -> Font {
        .custom("Avenir Next", size: size).weight(weight)
    }
}

struct SettingsView: View {
    @ObservedObject var controller: Controller
    @ObservedObject var store: ConfigStore
    @ObservedObject var device: NuimoDevice
    @State private var page = Page.gestures
    @State private var profileID = Profile.defaultID
    @State private var part: NuimoPart?

    enum Page: String, CaseIterable, Identifiable {
        case gestures, notifications, timers, settings
        var id: String { rawValue }
        var icon: String {
            switch self {
            case .gestures: return "dial.medium"
            case .notifications: return "bell"
            case .timers: return "timer"
            case .settings: return "slider.horizontal.3"
            }
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            header
            HStack(spacing: 0) {
                navigation.frame(width: 190)
                switch page {
                case .gestures: gestures
                case .notifications: NotificationRulesEditor(store: store, controller: controller)
                case .timers: TimersEditor(store: store, controller: controller)
                case .settings: GeneralEditor(controller: controller, store: store)
                }
            }
            .frame(maxHeight: .infinity)
        }
        .scrollContentBackground(.hidden)
        .background(Style.background)
        .font(Style.font(13))
        .tint(Style.accent)
        .preferredColorScheme(.dark)
        .frame(minWidth: 1180, minHeight: 700)
    }

    // MARK: Header

    private var header: some View {
        HStack(spacing: 6) {
            Text("Nuimo Control").font(Style.font(32, .bold)).foregroundStyle(.white)
                .accessibilityAddTraits(.isHeader)
            Spacer()
            if page == .gestures {
                ForEach(store.config.profiles) { profileTab($0) }
                Menu {
                    ForEach(addableApps, id: \.id) { app in
                        Button(app.name) {
                            store.addProfile(bundleID: app.id, name: app.name)
                            profileID = app.id
                        }
                    }
                    if addableApps.isEmpty { Text("Open the app you want to add first") }
                } label: {
                    Image(systemName: "plus").font(.system(size: 17, weight: .medium)).foregroundStyle(.white)
                        .frame(width: 36, height: 36).contentShape(Rectangle())
                }
                .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).fixedSize()
                .help("Add a profile for a running app")
                .accessibilityLabel("Add an app")
            }
        }
        .padding(.horizontal, 24)
        .frame(height: 64)
    }

    private func profileTab(_ profile: Profile) -> some View {
        let isSelected = profile.id == selectedProfile.wrappedValue.id
        return Button { profileID = profile.id } label: {
            VStack(spacing: 5) {
                Group {
                    if profile.isDefault {
                        Image(systemName: "circle.grid.2x2").font(.system(size: 19))
                            .foregroundStyle(isSelected ? Style.accent : .white)
                    } else if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: profile.id) {
                        Image(nsImage: NSWorkspace.shared.icon(forFile: url.path)).resizable()
                    } else {
                        Image(systemName: "app.dashed").font(.system(size: 19)).foregroundStyle(.white)
                    }
                }
                .frame(width: 26, height: 26)
                Rectangle().fill(isSelected ? Style.accent : .clear).frame(width: 36, height: 2)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(profile.isDefault ? "All apps" : profile.name)
        .accessibilityLabel(profile.isDefault ? "All apps" : profile.name)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    // MARK: Navigation

    private var navigation: some View {
        VStack(alignment: .leading, spacing: 16) {
            Spacer()
            ForEach(Page.allCases) { item in
                Button { page = item } label: {
                    HStack(spacing: 10) {
                        Image(systemName: item.icon).font(.system(size: 16)).frame(width: 24)
                        Text(item.rawValue.uppercased()).font(Style.font(13, .semibold))
                    }
                    .foregroundStyle(page == item ? .black : .white)
                    .padding(.leading, 12).padding(.trailing, 14)
                    .frame(height: 40)
                    .background(UnevenRoundedRectangle(bottomTrailingRadius: 4, topTrailingRadius: 4)
                        .fill(page == item ? Style.accent : .clear))
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(page == item ? .isSelected : [])
            }
            Spacer()
            status.padding(.leading, 18).padding(.bottom, 18)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var status: some View {
        HStack(spacing: 8) {
            if device.state == .connected {
                if let b = device.battery {
                    Image(systemName: b > 60 ? "battery.100" : b > 25 ? "battery.50" : "battery.25")
                        .foregroundStyle(b > 25 ? .green : .orange)
                    Text("\(b)%")
                }
                Text("Connected")
            } else {
                Circle().fill(.orange).frame(width: 8, height: 8)
                Text(device.state.rawValue).lineLimit(2)
            }
        }
        .font(Style.font(12, .medium)).foregroundStyle(.white)
        .padding(.horizontal, 12).padding(.vertical, 9)
        .background(RoundedRectangle(cornerRadius: 4).fill(.black))
        .overlay(RoundedRectangle(cornerRadius: 4).strokeBorder(.white.opacity(0.16)))
        .help(device.firmware.map { "Firmware \($0)" } ?? "")
        .accessibilityElement(children: .combine)
    }

    // MARK: Gestures

    private var gestures: some View {
        HStack(spacing: 0) {
            VStack(spacing: 18) {
                NuimoMap(profile: selectedProfile.wrappedValue, model: device.model, selection: $part)
                Button { part = .ring } label: {
                    Text("CUSTOMIZE").font(Style.font(13, .bold)).foregroundStyle(.black)
                        .padding(.horizontal, 18).frame(height: 46)
                        .background(Capsule().fill(Style.accent))
                        .shadow(color: Style.accent.opacity(0.35), radius: 6, y: 3)
                }
                .buttonStyle(.plain)
                .opacity(part == nil ? 1 : 0).disabled(part != nil)
                .accessibilityHidden(part != nil)
            }
            .padding(.bottom, 26)
            if let part {
                PartEditor(part: part, profile: selectedProfile, store: store,
                           close: { self.part = nil },
                           remove: { store.removeProfile(id: profileID); profileID = Profile.defaultID })
                    .frame(width: 350)
                    .transition(.move(edge: .trailing))
            }
        }
        .animation(.easeOut(duration: 0.2), value: part == nil)
        .clipped()
    }

    private var addableApps: [(id: String, name: String)] {
        let existing = Set(store.config.profiles.map(\.id))
        return NSWorkspace.shared.runningApplications
            .filter { $0.activationPolicy == .regular }
            .compactMap { app in
                guard let id = app.bundleIdentifier, !existing.contains(id) else { return nil }
                return (id, app.localizedName ?? id)
            }
            .sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }

    private var selectedProfile: Binding<Profile> {
        let id = profileID
        return Binding(
            get: { store.config.profiles.first { $0.id == id } ?? store.defaultProfile },
            set: { new in
                if let i = store.config.profiles.firstIndex(where: { $0.id == id }) {
                    store.config.profiles[i] = new
                }
            })
    }
}

private struct TimersEditor: View {
    @ObservedObject var store: ConfigStore
    let controller: Controller

    var body: some View {
        Form {
            Section {
                Stepper("Focus: \(store.config.focusMinutes) min", value: $store.config.focusMinutes, in: 1...99)
                Stepper("Break: \(store.config.breakMinutes) min", value: $store.config.breakMinutes, in: 0...30)
            } header: {
                Text("Focus timer")
            } footer: {
                FooterText(text: "Use the gesture set to “Focus timer”, turn the dial to choose the minutes, then press to start. The Nuimo shows the minutes left once a minute and counts the last minute in seconds. Use the gesture again to see the time left; twice in a row stops it. Set the break to 0 to skip it.")
            }

            Section {
                Toggle("Count down to calendar events", isOn: $store.config.meetingCountdown)
                Stepper("Start \(store.config.meetingLeadMinutes) min before",
                        value: $store.config.meetingLeadMinutes, in: 1...30)
                if !controller.meetings.hasAccess {
                    Button("Allow Calendar Access…") {
                        controller.meetings.requestAccess()
                        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Calendars") {
                            NSWorkspace.shared.open(url)
                        }
                    }
                }
            } header: {
                Text("Meeting countdown")
            } footer: {
                FooterText(text: "Uses the calendars in the macOS Calendar app. The gesture set to “Join next meeting” opens the Zoom, Meet or Teams link of a meeting that is about to start or under way.")
            }
        }
        .formStyle(.grouped)
    }
}

private struct NotificationRulesEditor: View {
    @ObservedObject var store: ConfigStore
    @ObservedObject var controller: Controller

    var body: some View {
        Form {
            Section {
                if store.config.notificationRules.isEmpty {
                    Text("No rules yet. Add one to show an emoji when an app notifies you.")
                        .foregroundStyle(.secondary)
                }
                ForEach($store.config.notificationRules) { $rule in
                    HStack {
                        TextField("", text: $rule.emoji, prompt: Text("🔔"))
                            .textFieldStyle(.roundedBorder).frame(width: 44)
                        TextField("", text: $rule.app, prompt: Text("Any app"))
                            .textFieldStyle(.roundedBorder).frame(minWidth: 110)
                        Menu {
                            Button("Any app") { rule.app = "" }
                            Divider()
                            ForEach(appNames, id: \.self) { name in Button(name) { rule.app = name } }
                        } label: { Image(systemName: "chevron.down") }
                            .menuStyle(.borderlessButton).fixedSize()
                        TextField("", text: $rule.contains, prompt: Text("containing… (optional)"))
                            .textFieldStyle(.roundedBorder).frame(minWidth: 120)
                        Stepper("\(Int(rule.seconds)) s", value: $rule.seconds, in: 1...25).fixedSize()
                        Button {
                            store.config.notificationRules.removeAll { $0.id == rule.id }
                        } label: { Image(systemName: "trash") }
                            .buttonStyle(.borderless)
                    }
                }
                Button("Add Rule") { store.config.notificationRules.append(NotificationRule()) }
            } header: {
                Text("When a notification arrives, show an emoji")
            } footer: {
                FooterText(text: "The first matching rule wins, so put specific rules above an “Any app” one. Only banners that actually appear on screen are seen, so notifications hidden by a Focus mode are not shown on the Nuimo.")
            }
        }
        .formStyle(.grouped)
    }

    /// Apps that have notified since launch first, then running apps.
    private var appNames: [String] {
        let running = NSWorkspace.shared.runningApplications
            .filter { $0.activationPolicy == .regular }
            .compactMap(\.localizedName)
            .sorted { $0.localizedCaseInsensitiveCompare($1) == .orderedAscending }
        var seen = Set<String>()
        return (controller.recentNotificationApps + running).filter { seen.insert($0).inserted }
    }
}

private struct FooterText: View {
    let text: String

    var body: some View {
        Text(text).font(Style.font(12)).foregroundStyle(.secondary)
            .multilineTextAlignment(.leading).frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// The panel that opens beside the drawing for the chosen part.
private struct PartEditor: View {
    let part: NuimoPart
    @Binding var profile: Profile
    @ObservedObject var store: ConfigStore
    let close: () -> Void
    let remove: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(part.title).font(Style.font(20, .bold)).foregroundStyle(.white)
                        .accessibilityAddTraits(.isHeader)
                    Text(profile.isDefault ? "All apps" : profile.name).foregroundStyle(.secondary)
                }
                Spacer()
                Button(action: close) {
                    Image(systemName: "xmark").font(.system(size: 14, weight: .semibold)).foregroundStyle(.white)
                        .frame(width: 28, height: 28).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .keyboardShortcut(.cancelAction)
                .accessibilityLabel("Close")
            }
            .padding(20)
            Form {
                Section {
                    if part == .ring {
                        ContinuousEditor(action: $profile.dial, allowInherit: !profile.isDefault,
                                         title: "Turn", more: "Clockwise", less: "Anticlockwise",
                                         steps: "Steps per full turn")
                    }
                    if part == .sensor {
                        Toggle("Hover and waves", isOn: $store.config.hoverEnabled)
                        ContinuousEditor(action: $profile.hover, allowInherit: !profile.isDefault,
                                         title: "Raise / lower hand", more: "Raise", less: "Lower",
                                         steps: "Steps over full height")
                    }
                    ForEach(part.gestures) { g in
                        if part == .top {
                            VStack(alignment: .leading, spacing: 4) {
                                Text(g.label)
                                Text(g == .longTouchTop ? "Turns hover on or off. Built into the Nuimo."
                                     : "Not available: the Nuimo does not report this tap.").foregroundStyle(.secondary)
                            }
                        } else {
                            ActionRow(title: g.label, action: binding(for: g), allowInherit: !profile.isDefault)
                        }
                    }
                } footer: {
                    if part == .left || part == .right || part == .bottom {
                        FooterText(text: "Touch lightly without clicking. A touch longer than about a second counts as a hold.\n\nIf the edges stop responding, that is a fault in the Nuimo: press it firmly once, wait two seconds, then swipe across it.")
                    }
                    if part == .sensor {
                        FooterText(text: "If the Nuimo does not react to your hand, hold its top edge for half a second until one light appears. Holding again switches it off, and it also switches off about a minute after it last saw a hand.")
                    }
                }
            }
            .formStyle(.grouped)
            // A key recorder must not carry over to another part or app.
            .id(part.id + profile.id)
            if !profile.isDefault {
                Button("Remove \(profile.name)", role: .destructive, action: remove)
                    .buttonStyle(.plain).foregroundStyle(.red)
                    .padding(20)
            }
        }
        .frame(maxHeight: .infinity, alignment: .top)
        .background(Style.panel)
    }

    private func binding(for g: Gesture) -> Binding<Action> {
        Binding(get: { profile.action(for: g) },
                set: { profile.gestures[g.rawValue] = $0 })
    }
}

private struct ContinuousEditor: View {
    @Binding var action: DialAction
    let allowInherit: Bool
    let title: String
    let more: String
    let less: String
    let steps: String

    var body: some View {
        Picker(title, selection: $action.kind) {
            ForEach(DialKind.allCases.filter { $0 != .inherit || allowInherit }) {
                Text($0.label).tag($0)
            }
        }
        if action.kind != .none && action.kind != .inherit {
            LabeledContent("Sensitivity") {
                HStack {
                    Slider(value: $action.sensitivity, in: 0.2...2.0, step: 0.1).frame(width: 140)
                    Text(String(format: "%.1f×", action.sensitivity))
                        .monospacedDigit().frame(width: 36, alignment: .trailing)
                }
            }
        }
        if action.kind == .keys {
            LabeledContent(more) { KeyRecorder(combo: $action.clockwise) }
            LabeledContent(less) { KeyRecorder(combo: $action.counterClockwise) }
            Stepper("\(steps): \(action.stepsPerTurn)", value: $action.stepsPerTurn, in: 2...120, step: 2)
        }
    }
}

private struct ActionRow: View {
    let title: String
    @Binding var action: Action
    let allowInherit: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title)
            Picker(title, selection: $action.kind) {
                ForEach(ActionKind.allCases.filter { $0 != .inherit || allowInherit }) {
                    Text($0.label).tag($0)
                }
            }
            .labelsHidden()
            switch action.kind {
            case .keystroke:
                KeyRecorder(combo: $action.key)
            case .shell:
                TextField("", text: $action.text, prompt: Text("e.g. open -a Music")).textFieldStyle(.roundedBorder)
            case .showEmoji:
                TextField("", text: $action.text, prompt: Text("🙂")).textFieldStyle(.roundedBorder).frame(width: 60)
            case .shortcut:
                TextField("", text: $action.text, prompt: Text("Shortcut name")).textFieldStyle(.roundedBorder)
            default:
                EmptyView()
            }
        }
    }
}

/// Click, then press a key combination. Escape cancels.
struct KeyRecorder: View {
    @Binding var combo: KeyCombo?
    @State private var recording = false
    @State private var monitor: Any?

    var body: some View {
        Button(recording ? "Press keys…" : (combo?.display ?? "Record")) {
            recording ? stop() : start()
        }
        .frame(minWidth: 90)
        .onDisappear(perform: stop)
    }

    private func start() {
        recording = true
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            let mods = event.modifierFlags.intersection([.control, .option, .shift, .command])
            if !(event.keyCode == 53 && mods.isEmpty) { combo = KeyCombo(event: event) }
            stop()
            return nil
        }
    }

    private func stop() {
        if let m = monitor { NSEvent.removeMonitor(m) }
        monitor = nil
        recording = false
    }
}

private struct GeneralEditor: View {
    @ObservedObject var controller: Controller
    @ObservedObject var store: ConfigStore

    var body: some View {
        Form {
            Section {
                Toggle("Hover and waves", isOn: $store.config.hoverEnabled)
                Toggle("Show feedback on the Nuimo", isOn: $store.config.ledFeedback)
                Toggle("Show on screen", isOn: $store.config.screenDisplay)
                Toggle("Keep dial awake", isOn: $store.config.keepAwake)
            }
            Section("What the Nuimo is sending") {
                if controller.events.isEmpty {
                    Text("Turn, press or swipe the Nuimo.").foregroundStyle(.secondary)
                }
                ForEach(Array(controller.events.enumerated()), id: \.offset) { _, line in
                    Text(line).font(.system(.caption, design: .monospaced))
                }
            }
        }
        .formStyle(.grouped)
    }
}
