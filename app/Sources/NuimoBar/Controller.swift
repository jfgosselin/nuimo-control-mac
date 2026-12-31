import AppKit
import Combine
import Foundation

/// Glue: takes input from the Nuimo, looks up the mapping for the frontmost
/// app and performs it, with feedback on the LED matrix.
final class Controller: ObservableObject {
    let device = NuimoDevice()
    let store = ConfigStore()
    private let screen = ScreenDisplay()

    /// Most recent input first, for the live view in Settings.
    @Published private(set) var events: [String] = []

    private var keyAccumulator = 0.0
    private var scrollAccumulator = 0.0
    private var lastRotation = Date.distantPast
    private var settings = Set<AnyCancellable>()
    /// What the on-screen display says about the action being performed.
    private var caption = (title: "", detail: "")
    private var dialPosition = 0.0

    init() {
        device.onGesture = { [weak self] g in self?.handle(g) }
        device.onRotate = { [weak self] d in self?.handleRotation(d) }
        device.onHover = { [weak self] h in self?.handleHover(h) }
        store.$config.map(\.keepAwake).removeDuplicates()
            .sink { [weak self] in self?.device.keepsAwake = $0 }.store(in: &settings)
        device.$battery.compactMap { $0 }.removeDuplicates()
            .sink { [weak self] in self?.logBattery($0) }.store(in: &settings)
        store.$config.map(\.screenDisplay).removeDuplicates()
            .sink { [weak self] in self?.screen.isEnabled = $0 }.store(in: &settings)
        let workspace = NSWorkspace.shared.notificationCenter
        for (name, isOn) in [(NSWorkspace.screensDidSleepNotification, false),
                             (NSWorkspace.screensDidWakeNotification, true)] {
            workspace.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                self?.device.isScreenOn = isOn
            }
        }
        device.onRaw = { [weak self] name, bytes in self?.logRaw(name, bytes) }

        focus.show = { [weak self] matrix, seconds in
            guard let self else { return }
            self.device.show(matrix, seconds: seconds)
            self.screen.show(matrix, title: self.focus.status ?? "Focus timer", seconds: seconds)
        }
        focus.onEvent = { [weak self] text in self?.log(text) }
        focus.onStart = { [weak self] minutes in
            guard let self, self.store.config.focusMinutes != minutes else { return }
            self.store.config.focusMinutes = minutes
        }

        meetings.isEnabled = { [weak self] in self?.store.config.meetingCountdown ?? false }
        meetings.leadMinutes = { [weak self] in self?.store.config.meetingLeadMinutes ?? 10 }
        meetings.show = { [weak self] matrix, seconds in
            // A running countdown in its final minute owns the display.
            guard let self, !(self.focus.phase != .idle && self.focus.secondsLeft <= 60) else { return }
            self.device.show(matrix, seconds: seconds)
            self.screen.show(matrix, title: self.meetings.status ?? "Meeting starting", seconds: seconds)
        }
        meetings.onEvent = { [weak self] text in self?.log(text) }
        meetings.start()
        notifications.onBanner = { [weak self] banner in self?.handle(banner) }
        notifications.start()
        logRaw("accessibility \(SystemActions.canPostEvents ? "granted" : "NOT granted")", [])
        // Lets scripts draw on the display: post a distributed notification named
        // "co.theforge.NuimoBar.led" whose object is "<81 cells>|<seconds>|<brightness>"
        // or "emoji:<character>|<seconds>|<brightness>".
        // Cells run row by row; "#" or "1" is lit. Seconds and brightness are optional.
        DistributedNotificationCenter.default().addObserver(
            forName: Notification.Name("co.theforge.NuimoBar.led"), object: nil, queue: .main
        ) { [weak self] note in
            guard let self, let text = note.object as? String else { return }
            let parts = text.split(separator: "|", omittingEmptySubsequences: false).map(String.init)
            var matrix = LEDMatrix()
            let pattern = parts.first ?? ""
            if pattern.hasPrefix("emoji:"), let glyph = pattern.dropFirst(6).first {
                matrix = LEDMatrix(glyph: String(glyph))
            } else {
                for (i, ch) in pattern.prefix(81).enumerated() where ch == "#" || ch == "1" {
                    matrix.bits[i] = true
                }
            }
            let seconds = parts.count > 1 ? Double(parts[1]) ?? 1.5 : 1.5
            let brightness = parts.count > 2 ? Double(parts[2]) ?? 1.0 : 1.0
            self.device.show(matrix, brightness: brightness, seconds: seconds)
            if matrix != LEDMatrix() { self.screen.show(matrix, title: "", seconds: seconds) }
        }
        device.onConnect = { [weak self] in
            guard let self else { return }
            self.log("Connected")
            if self.store.config.ledFeedback { self.device.show(.hello, seconds: 1.0, fade: true) }
            self.screen.show(.hello, title: "Nuimo connected", seconds: 1.5)
        }
    }

    private var frontBundleID: String? {
        let id = NSWorkspace.shared.frontmostApplication?.bundleIdentifier
        return id == Bundle.main.bundleIdentifier ? nil : id
    }

    private func log(_ s: String) {
        events.insert(s, at: 0)
        if events.count > 40 { events.removeLast(events.count - 40) }
    }

    /// Raw sensor bytes go to ~/Library/Logs/NuimoBar/raw.log for diagnosing gestures.
    private lazy var rawLog: FileHandle? = {
        let dir = FileManager.default.urls(for: .libraryDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Logs/NuimoBar", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let url = dir.appendingPathComponent("raw.log")
        // Keep history across launches so intermittent problems can be traced, but cap the size.
        let size = (try? FileManager.default.attributesOfItem(atPath: url.path)[.size] as? Int) ?? nil
        if size == nil || size! > 1_000_000 {
            FileManager.default.createFile(atPath: url.path, contents: nil)
        }
        let handle = try? FileHandle(forWritingTo: url)
        handle?.seekToEndOfFile()
        return handle
    }()

    /// One line per change, in ~/Library/Logs/NuimoBar/battery.csv, to see how long a charge lasts.
    private func logBattery(_ percent: Int) {
        let url = FileManager.default.urls(for: .libraryDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Logs/NuimoBar/battery.csv")
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        if !FileManager.default.fileExists(atPath: url.path) {
            try? Data("time,percent,keep_awake\n".utf8).write(to: url)
        }
        guard let handle = try? FileHandle(forWritingTo: url) else { return }
        defer { try? handle.close() }
        _ = try? handle.seekToEnd()
        let line = "\(Date().ISO8601Format()),\(percent),\(store.config.keepAwake ? "on" : "off")\n"
        try? handle.write(contentsOf: Data(line.utf8))
    }

    private func logRaw(_ name: String, _ bytes: [UInt8]) {
        let hex = bytes.map { String(format: "%02x", $0) }.joined(separator: " ")
        let line = String(format: "%.2f %@ %@\n", Date().timeIntervalSince1970, name, hex)
        rawLog?.write(Data(line.utf8))
        // Surface the touch and hover sensors in the live view so it is obvious
        // whether the Nuimo is reporting them at all.
        if name == "touch" || name == "fly" {
            log("Sensor \(name == "fly" ? "hover" : "touch"): \(hex)")
        }
    }

    private func show(_ m: LEDMatrix, seconds: Double = 1.0) {
        if store.config.ledFeedback { device.show(m, seconds: seconds) }
        screen.show(m, title: caption.title, detail: caption.detail, seconds: seconds)
    }

    // MARK: Timers

    let focus = FocusTimer()
    let meetings = MeetingWatcher()

    /// Starts a session with the saved length, or stops the one in progress.
    func toggleFocusTimer() {
        if focus.phase == .idle {
            focus.breakMinutes = store.config.breakMinutes
            focus.startWork(minutes: store.config.focusMinutes)
        } else {
            focus.stop()
        }
    }

    // MARK: Notifications

    private let notifications = NotificationWatcher()

    /// Apps seen notifying since launch, offered when writing a rule.
    @Published private(set) var recentNotificationApps: [String] = []

    private func handle(_ banner: NotificationWatcher.Banner) {
        logRaw("banner app=\(banner.app)", [])
        if !recentNotificationApps.contains(banner.app) {
            recentNotificationApps.insert(banner.app, at: 0)
            if recentNotificationApps.count > 12 { recentNotificationApps.removeLast() }
        }
        let text = banner.title + " " + banner.body
        if let rule = store.config.notificationRules.first(where: { $0.matches(app: banner.app, text: text) }),
           let glyph = rule.emoji.first {
            log("Notification from \(banner.app) → \(rule.emoji)")
            logRaw("banner matched rule \(rule.emoji)", [])
            device.show(LEDMatrix(glyph: String(glyph)), seconds: rule.seconds, fade: true)
            screen.show(LEDMatrix(glyph: String(glyph)), title: banner.app, detail: "Notification", seconds: rule.seconds)
        } else {
            log("Notification from \(banner.app) (no rule)")
        }
    }

    // MARK: Gestures

    private func handle(_ g: Gesture) {
        // While a focus-timer length is being chosen, press starts it.
        if g == .press, focus.press() { return }
        // The Nuimo has already switched its own sensor, and does not say which way.
        if g == .longTouchTop {
            log("\(g.label) → hover on or off")
            screen.show(.side(g), title: "Hover on / off", detail: g.label, seconds: 1.5)
            return
        }
        if g == .flyLeft || g == .flyRight || g == .wave {
            guard store.config.hoverEnabled else { return }
        }
        if g == .flyLeft || g == .flyRight {
            // One physical wave often reports both directions a fraction of a
            // second apart; keep the first. The same pass also streams height
            // readings, which must not count as a hover or a quick wave.
            let now = Date()
            guard now.timeIntervalSince(lastDirectionalWave) > 0.6 else { return }
            lastDirectionalWave = now
            hoverSuppressedUntil = now.addingTimeInterval(0.6)
            hoverEndTimer?.invalidate()
            hoverEngaged = false
        }
        let action = store.action(for: g, bundleID: frontBundleID)
        log("\(g.label) → \(action.summary)")
        logRaw("gesture \(g.rawValue) -> \(action.kind.rawValue)", [])
        caption = (action.summary, g.label)
        if !SystemActions.canPostEvents, action.kind.needsAccessibility { caption.detail = "Needs Accessibility access" }
        switch action.kind {
        case .inherit, .none:
            caption = (g.label, "No action set")
            show(.side(g), seconds: 1.5)
        case .playPause:
            SystemActions.press(.play); show(.playPause)
        case .nextTrack:
            SystemActions.press(.next); show(.next)
        case .previousTrack:
            SystemActions.press(.previous); show(.previous)
        case .muteToggle:
            if let muted = SystemActions.toggleMute() {
                caption.title = muted ? "Muted" : "Unmuted"
                show(muted ? .mute : .level(Double(SystemActions.volume ?? 0)))
            }
        case .missionControl:
            SystemActions.dock(.missionControl); show(.dot, seconds: 0.3)
        case .appWindows:
            SystemActions.dock(.appWindows); show(.dot, seconds: 0.3)
        case .showDesktop:
            SystemActions.dock(.showDesktop); show(.dot, seconds: 0.3)
        case .spaceLeft:
            SystemActions.send(KeyCombo(keyCode: 123, modifiers: .control, key: "←")); show(.previous, seconds: 0.4)
        case .spaceRight:
            SystemActions.send(KeyCombo(keyCode: 124, modifiers: .control, key: "→")); show(.next, seconds: 0.4)
        case .keystroke:
            if let k = action.key { SystemActions.send(k); show(.dot, seconds: 0.3) }
        case .shell:
            SystemActions.runShell(action.text); show(.dot, seconds: 0.3)
        case .shortcut:
            SystemActions.runShortcut(action.text); show(.dot, seconds: 0.3)
        case .focusTimer:
            focus.breakMinutes = store.config.breakMinutes
            focus.trigger(defaultMinutes: store.config.focusMinutes)
        case .joinMeeting:
            let joined = meetings.joinNext()
            if !joined { caption.title = "No meeting to join" }
            show(joined ? .dot : LEDMatrix(glyph: "❌"), seconds: 0.8)
        case .showEmoji:
            // Deliberate output, so it ignores the feedback toggle.
            if let first = action.text.first {
                device.show(LEDMatrix(glyph: String(first)), seconds: 3)
                screen.show(LEDMatrix(glyph: String(first)), title: caption.title, detail: caption.detail, seconds: 3)
            }
        }
    }

    // MARK: Dial

    private func handleRotation(_ delta: Int) {
        if focus.isCapturingInput {
            focus.rotate(turns: Double(delta) / NuimoDevice.unitsPerTurn)
            return
        }
        let now = Date()
        if now.timeIntervalSince(lastRotation) > 0.5 {
            // A fresh turn: drop leftovers and log once rather than per tick.
            keyAccumulator = 0
            scrollAccumulator = 0
            let dial = store.dial(bundleID: frontBundleID)
            log("Dial \(delta > 0 ? "clockwise" : "anticlockwise") → \(dial.kind.label)")
        }
        lastRotation = now

        let dial = store.dial(bundleID: frontBundleID)
        let turns = Double(delta) / NuimoDevice.unitsPerTurn
        if dial.kind == .none || dial.kind == .inherit { showMovement("Dial", turns, detail: "No action set") }
        apply(dial, turns: turns)
    }

    // MARK: Hover

    private var hoverStart = Date.distantPast
    private var hoverLast = Date.distantPast
    private var hoverPrevious: Int?
    private var hoverEngaged = false
    private var hoverEndTimer: Timer?
    private var hoverBanked = 0
    private var hoverSuppressedUntil = Date.distantPast
    private var lastDirectionalWave = Date.distantPast

    /// The Nuimo reports hand height about eight times a second while a hand is
    /// in range. A hand that stays is a continuous control (raise = more); one
    /// that passes straight through counts as a quick wave.
    private func handleHover(_ height: Int) {
        let now = Date()
        guard store.config.hoverEnabled, now >= hoverSuppressedUntil else { return }
        if now.timeIntervalSince(hoverLast) > 0.4 {
            hoverStart = now
            hoverPrevious = nil
            hoverEngaged = false
            hoverBanked = 0
            keyAccumulator = 0
            scrollAccumulator = 0
        }
        hoverLast = now
        hoverEndTimer?.invalidate()
        hoverEndTimer = Timer.scheduledTimer(withTimeInterval: 0.4, repeats: false) { [weak self] _ in
            guard let self else { return }
            // A directional wave reported in the meantime takes precedence.
            if !self.hoverEngaged, Date() >= self.hoverSuppressedUntil,
               self.hoverLast.timeIntervalSince(self.hoverStart) < 0.3 {
                self.handle(.wave)
            }
        }
        defer { hoverPrevious = height }
        guard let previous = hoverPrevious else { return }
        var change = height - previous
        // Big jumps are the hand entering or leaving range, not deliberate movement.
        guard abs(change) <= 80 else { return }
        // Until the hand has stayed long enough to rule out a passing wave, bank
        // the movement instead of dropping it, then apply it in one go. Otherwise
        // a quick deliberate raise or lower is mostly over before it counts.
        guard now.timeIntervalSince(hoverStart) >= 0.35 else {
            hoverBanked += change
            return
        }
        change += hoverBanked
        hoverBanked = 0
        guard change != 0 else { return }
        let hover = store.hover(bundleID: frontBundleID)
        if !hoverEngaged {
            hoverEngaged = true
            log("Hover → \(hover.kind.label)")
        }
        apply(hover, turns: Double(change) / 500.0)
    }

    // MARK: Continuous controls

    /// Applies a dial-style action; one "turn" is a full dial rotation or the full hover range.
    private func apply(_ dial: DialAction, turns rawTurns: Double) {
        let turns = rawTurns * max(0.05, dial.sensitivity)
        switch dial.kind {
        case .inherit, .none:
            break
        case .volume:
            if let v = SystemActions.volume {
                let new = max(0, min(1, v + Float(turns)))
                SystemActions.setVolume(new)
                caption = ("Volume", "\(Int((new * 100).rounded())) %")
                show(.level(Double(new)))
            } else {
                // No software volume on this output: fall back to the volume keys.
                showMovement("Volume", rawTurns)
                stepKeys(turns, stepsPerTurn: 16) { SystemActions.press($0 ? .soundUp : .soundDown) }
            }
        case .scrollVertical, .scrollHorizontal:
            showMovement("Scroll", rawTurns)
            scrollAccumulator += turns * 1600
            let px = Int32(scrollAccumulator.rounded(.towardZero))
            guard px != 0 else { break }
            scrollAccumulator -= Double(px)
            if dial.kind == .scrollVertical {
                SystemActions.scroll(vertical: -px)
            } else {
                SystemActions.scroll(horizontal: -px)
            }
        case .keys:
            let key = turns > 0 ? dial.clockwise : dial.counterClockwise
            showMovement("Keystrokes", rawTurns, detail: key?.display ?? "Not set")
            stepKeys(turns, stepsPerTurn: dial.stepsPerTurn) { clockwise in
                if let k = clockwise ? dial.clockwise : dial.counterClockwise { SystemActions.send(k) }
            }
        }
    }

    /// The Nuimo shows nothing for these, so this is on the Mac's screen only.
    private func showMovement(_ title: String, _ turns: Double, detail: String? = nil) {
        dialPosition = (dialPosition + turns).truncatingRemainder(dividingBy: 1)
        let direction = SystemActions.canPostEvents ? (turns > 0 ? "Clockwise" : "Anticlockwise") : "Needs Accessibility access"
        screen.show(.ring(dialPosition), title: title, detail: detail ?? direction, seconds: 1)
    }

    /// Turns continuous rotation into discrete steps.
    private func stepKeys(_ turns: Double, stepsPerTurn: Int, _ fire: (Bool) -> Void) {
        keyAccumulator += turns * Double(max(1, stepsPerTurn))
        while keyAccumulator >= 1 { keyAccumulator -= 1; fire(true) }
        while keyAccumulator <= -1 { keyAccumulator += 1; fire(false) }
    }
}
