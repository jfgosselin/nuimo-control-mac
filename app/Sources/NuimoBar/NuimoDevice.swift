import CoreBluetooth
import Foundation

/// Talks to a Senic Nuimo over Bluetooth LE: finds it, keeps it connected,
/// turns its notifications into gestures and writes frames to its LED matrix.
final class NuimoDevice: NSObject, ObservableObject, CBCentralManagerDelegate, CBPeripheralDelegate {
    enum State: String {
        case starting = "Starting…"
        case bluetoothOff = "Bluetooth is off"
        case unauthorized = "Bluetooth permission needed"
        case scanning = "Searching for Nuimo…"
        case connecting = "Connecting…"
        case connected = "Connected"
    }

    /// One full turn of the dial reports roughly this many units.
    static let unitsPerTurn = 2650.0

    @Published private(set) var state: State = .starting
    @Published private(set) var battery: Int?
    @Published private(set) var firmware: String?
    @Published private(set) var hardware: String?
    /// The colour: "Black", "White" or "Gold".
    @Published private(set) var model: String?

    /// The setting; it only takes effect while the screen is on, to spare the battery.
    var keepsAwake = true { didSet { if keepsAwake != oldValue { scheduleKeepAwake() } } }
    var isScreenOn = true { didSet { scheduleKeepAwake() } }

    var onGesture: ((Gesture) -> Void)?
    var onRotate: ((Int) -> Void)?
    var onConnect: (() -> Void)?
    /// Height of a hand above the Nuimo, 0...250, while it hovers in range.
    var onHover: ((Int) -> Void)?
    /// Undecoded bytes from the button, touch and fly sensors, for diagnostics.
    var onRaw: ((String, [UInt8]) -> Void)?

    private enum ID {
        static let battery = CBUUID(string: "2A19")
        static let model = CBUUID(string: "2A24")
        static let firmware = CBUUID(string: "2A26")
        static let hardware = CBUUID(string: "2A27")
        static let led = CBUUID(string: "F29B1524-CB19-40F3-BE5C-7241ECB82FD1")
        static let button = CBUUID(string: "F29B1529-CB19-40F3-BE5C-7241ECB82FD2")
        static let fly = CBUUID(string: "F29B1526-CB19-40F3-BE5C-7241ECB82FD2")
        static let swipe = CBUUID(string: "F29B1527-CB19-40F3-BE5C-7241ECB82FD2")
        static let rotation = CBUUID(string: "F29B1528-CB19-40F3-BE5C-7241ECB82FD2")
        static let flyCalibration = CBUUID(string: "F29B152C-CB19-40F3-BE5C-7241ECB82FD2")
        // F29B152A in the same service reboots the Nuimo into firmware-update
        // mode. It is deliberately not used anywhere in this app.
    }

    private var central: CBCentralManager!
    private var peripheral: CBPeripheral?
    private var ledCharacteristic: CBCharacteristic?
    private var flyCalibrationCharacteristic: CBCharacteristic?
    private var longPressTimer: Timer?
    private var lastLEDWrite = Date.distantPast
    private var pendingLED: Data?
    private var ledFlushScheduled = false
    private var ledShownUntil = Date.distantPast
    private var pendingLEDSeconds = 0.0
    private var keepAwakeTimer: Timer?
    private var lastInput = Date()
    private var keepAwakeActivity: NSObjectProtocol?

    override init() {
        super.init()
        central = CBCentralManager(delegate: self, queue: .main)
    }

    // MARK: Hover sensor

    var canCalibrateHover: Bool { state == .connected && flyCalibrationCharacteristic != nil }

    /// Asks the Nuimo to recalibrate its hover sensor against its current
    /// surroundings (per Senic's SDK). Nothing should be above it at the time.
    @discardableResult
    func calibrateHover() -> Bool {
        guard let p = peripheral, state == .connected, let ch = flyCalibrationCharacteristic else { return false }
        p.writeValue(Data([1]), for: ch, type: .withResponse)
        return true
    }

    // MARK: LED

    /// Shows a frame. Writes are throttled so a fast-spinning dial cannot flood the link.
    func show(_ matrix: LEDMatrix, brightness: Double = 1.0, seconds: Double = 1.5, fade: Bool = false) {
        pendingLED = matrix.payload(brightness: brightness, seconds: seconds, fade: fade)
        pendingLEDSeconds = min(25.5, max(0, seconds))
        flushLED()
    }

    private func flushLED() {
        guard let data = pendingLED, let p = peripheral, let ch = ledCharacteristic else { return }
        let wait = 0.06 - Date().timeIntervalSince(lastLEDWrite)
        if wait > 0 {
            guard !ledFlushScheduled else { return }
            ledFlushScheduled = true
            DispatchQueue.main.asyncAfter(deadline: .now() + wait) { [weak self] in
                self?.ledFlushScheduled = false
                self?.flushLED()
            }
            return
        }
        pendingLED = nil
        lastLEDWrite = Date()
        ledShownUntil = lastLEDWrite.addingTimeInterval(pendingLEDSeconds)
        p.writeValue(data, for: ch, type: .withoutResponse)
        scheduleKeepAwake()
    }

    /// Restarts the timer for the next blank frame. An overdue one, for example after
    /// the screen was off, goes out at once and wakes the dial.
    private func scheduleKeepAwake() {
        keepAwakeTimer?.invalidate()
        keepAwakeTimer = nil
        guard keepsAwake, isScreenOn, state == .connected, ledCharacteristic != nil else {
            if let activity = keepAwakeActivity { ProcessInfo.processInfo.endActivity(activity) }
            keepAwakeActivity = nil
            return
        }
        // Without this, App Nap may stretch the timer. The Mac can still sleep.
        if keepAwakeActivity == nil {
            keepAwakeActivity = ProcessInfo.processInfo.beginActivity(
                options: .userInitiatedAllowingIdleSystemSleep, reason: "Keeping the Nuimo's dial awake")
        }
        let due = KeepAwake.due(lastWrite: lastLEDWrite, shownUntil: ledShownUntil, hardware: hardware)
        // While paused, look every few seconds for someone coming back.
        let wait = isKeepAwakePaused ? 5 : max(0.001, due.timeIntervalSinceNow)
        let timer = Timer(timeInterval: wait, repeats: false) { [weak self] _ in
            guard let self else { return }
            self.isKeepAwakePaused ? self.scheduleKeepAwake() : self.show(LEDMatrix(), seconds: 0.1)
        }
        timer.tolerance = 0.2
        RunLoop.main.add(timer, forMode: .common)
        keepAwakeTimer = timer
    }

    private var isKeepAwakePaused: Bool {
        KeepAwake.isPaused(macIdle: KeepAwake.macIdle, nuimoIdle: Date().timeIntervalSince(lastInput))
    }

    // MARK: Central

    func centralManagerDidUpdateState(_ c: CBCentralManager) {
        switch c.state {
        case .poweredOn: startScan()
        case .unauthorized: state = .unauthorized
        case .poweredOff, .unsupported, .resetting, .unknown: state = .bluetoothOff
        @unknown default: state = .bluetoothOff
        }
    }

    private func startScan() {
        guard central.state == .poweredOn else { return }
        state = .scanning
        // The Nuimo only advertises the generic battery/device-info services,
        // so scan for everything and match on its name.
        central.scanForPeripherals(withServices: nil)
    }

    func centralManager(_ c: CBCentralManager, didDiscover p: CBPeripheral,
                        advertisementData ad: [String: Any], rssi: NSNumber) {
        let name = (ad[CBAdvertisementDataLocalNameKey] as? String) ?? p.name ?? ""
        guard name == "Nuimo", peripheral == nil, Self.isTrusted(p.identifier, known: knownNuimo) else { return }
        peripheral = p
        p.delegate = self
        c.stopScan()
        state = .connecting
        c.connect(p)
    }

    /// Any device can call itself Nuimo, so after the first one the app only connects to that one.
    static func isTrusted(_ id: UUID, known: String?) -> Bool { known == nil || known == id.uuidString }

    private var knownNuimo: String? {
        get { UserDefaults.standard.string(forKey: "nuimo") }
        set { UserDefaults.standard.set(newValue, forKey: "nuimo") }
    }

    var hasKnownNuimo: Bool { knownNuimo != nil }

    /// Drops the current Nuimo and takes the next one found.
    func forget() {
        knownNuimo = nil
        let old = peripheral
        reset()
        if let old { central.cancelPeripheralConnection(old) }
        startScan()
    }

    func centralManager(_ c: CBCentralManager, didConnect p: CBPeripheral) {
        p.discoverServices(nil)
    }

    func centralManager(_ c: CBCentralManager, didFailToConnect p: CBPeripheral, error: Error?) {
        reset()
        startScan()
    }

    func centralManager(_ c: CBCentralManager, didDisconnectPeripheral p: CBPeripheral, error: Error?) {
        guard p === peripheral else { return }
        ledCharacteristic = nil
        battery = nil
        scheduleKeepAwake()
        longPressTimer?.invalidate()
        guard c.state == .poweredOn else { reset(); return }
        // A pending connect never times out, so this picks the Nuimo back up
        // whenever it wakes or comes back into range.
        state = .connecting
        c.connect(p)
    }

    private func reset() {
        peripheral = nil
        flyCalibrationCharacteristic = nil
        ledCharacteristic = nil
        battery = nil
        scheduleKeepAwake()
    }

    // MARK: Peripheral

    func peripheral(_ p: CBPeripheral, didDiscoverServices error: Error?) {
        for s in p.services ?? [] { p.discoverCharacteristics(nil, for: s) }
    }

    func peripheral(_ p: CBPeripheral, didDiscoverCharacteristicsFor s: CBService, error: Error?) {
        // macOS can keep an old list after a firmware update, so record what it reports.
        onRaw?("service \(s.uuid.uuidString.prefix(8)): " + (s.characteristics ?? []).map { String($0.uuid.uuidString.prefix(8)) }.joined(separator: " "), [])
        for ch in s.characteristics ?? [] {
            switch ch.uuid {
            case ID.battery:
                p.readValue(for: ch)
                p.setNotifyValue(true, for: ch)
            case ID.model, ID.firmware, ID.hardware:
                p.readValue(for: ch)
            case ID.flyCalibration:
                flyCalibrationCharacteristic = ch
            case ID.led:
                ledCharacteristic = ch
                if knownNuimo == nil { knownNuimo = p.identifier.uuidString }
                state = .connected
                lastLEDWrite = Date()
                ledShownUntil = lastLEDWrite
                scheduleKeepAwake()
                onConnect?()
            case ID.button, ID.fly, ID.swipe, ID.rotation:
                // Subscribe only. Reading these returns a zero that would be
                // indistinguishable from a real "swipe left".
                p.setNotifyValue(true, for: ch)
            default:
                break
            }
        }
    }

    func peripheral(_ p: CBPeripheral, didUpdateNotificationStateFor ch: CBCharacteristic, error: Error?) {
        let short = String(ch.uuid.uuidString.prefix(8))
        let status = error.map { "FAILED \($0.localizedDescription)" } ?? (ch.isNotifying ? "on" : "off")
        onRaw?("subscribe \(short) \(status)", [])
    }

    func peripheral(_ p: CBPeripheral, didUpdateValueFor ch: CBCharacteristic, error: Error?) {
        guard p === peripheral, let d = ch.value, !d.isEmpty else { return }
        let bytes = [UInt8](d)
        if [ID.button, ID.swipe, ID.fly, ID.rotation].contains(ch.uuid) { lastInput = Date() }
        switch ch.uuid {
        case ID.button: onRaw?("button", bytes)
        case ID.swipe: onRaw?("touch", bytes)
        case ID.fly: onRaw?("fly", bytes)
        default: break
        }
        switch ch.uuid {
        case ID.battery:
            battery = Int(bytes[0])
        case ID.model:
            model = String(data: d, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines.union(.controlCharacters))
            onRaw?("model \(model ?? "?")", [])
        case ID.firmware:
            firmware = String(data: d, encoding: .utf8)
            onRaw?("firmware \(firmware ?? "?")", [])
        case ID.hardware:
            hardware = String(data: d, encoding: .utf8)
            onRaw?("hardware \(hardware ?? "?")", [])
            scheduleKeepAwake()
        case ID.rotation:
            if let delta = Self.rotation(bytes) { onRotate?(delta) }
        case ID.button:
            handleButton(pressed: bytes[0] != 0)
        case ID.swipe:
            if let g = Self.swipeGestures[bytes[0]] { onGesture?(g) }
        case ID.fly:
            switch bytes[0] {
            case 0: onGesture?(.flyLeft)
            case 1: onGesture?(.flyRight)
            case 4 where bytes.count >= 2: onHover?(Int(bytes[1]))
            default: break
            }
        default:
            break
        }
    }

    /// Signed little-endian movement since the last report; nil if there was none.
    static func rotation(_ bytes: [UInt8]) -> Int? {
        guard bytes.count >= 2 else { return nil }
        let delta = Int(Int16(bitPattern: UInt16(bytes[0]) | UInt16(bytes[1]) << 8))
        return delta == 0 ? nil : delta
    }

    static let swipeGestures: [UInt8: Gesture] = [
        0: .swipeLeft, 1: .swipeRight, 2: .swipeUp, 3: .swipeDown,
        4: .touchLeft, 5: .touchRight, 6: .touchTop, 7: .touchBottom,
        8: .longTouchLeft, 9: .longTouchRight, 10: .longTouchTop, 11: .longTouchBottom,
    ]

    /// A short click fires `.press` on release; holding for half a second fires `.longPress`.
    private func handleButton(pressed: Bool) {
        if pressed {
            longPressTimer?.invalidate()
            longPressTimer = Timer.scheduledTimer(withTimeInterval: 0.5, repeats: false) { [weak self] _ in
                self?.longPressTimer = nil
                self?.onGesture?(.longPress)
            }
        } else if let t = longPressTimer {
            t.invalidate()
            longPressTimer = nil
            onGesture?(.press)
        }
    }
}
