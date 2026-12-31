import XCTest
@testable import NuimoBar

final class NuimoBarTests: XCTestCase {
    private let start = Date(timeIntervalSince1970: 1_000)

    func testKeepAwakeIntervalDependsOnHardware() {
        XCTAssertEqual(KeepAwake.interval(hardware: "1.3"), 20)
        XCTAssertEqual(KeepAwake.interval(hardware: "1.4"), 2)
        XCTAssertEqual(KeepAwake.interval(hardware: nil), 20)
    }

    func testKeepAwakeWaitsForThePictureBeingShown() {
        XCTAssertEqual(KeepAwake.due(lastWrite: start, shownUntil: start + 1, hardware: "1.4"), start + 2)
        XCTAssertEqual(KeepAwake.due(lastWrite: start, shownUntil: start + 5, hardware: "1.4"), start + 5)
    }

    /// The firmware reads a duration of 0 as three minutes.
    func testKeepAwakeFrameIsBlankAndShort() {
        XCTAssertEqual([UInt8](LEDMatrix().payload(seconds: 0.1)), [UInt8](repeating: 0, count: 11) + [255, 1])
    }

    func testFrameBits() {
        var m = LEDMatrix()
        m.bits[0] = true
        m.bits[80] = true
        let bytes = [UInt8](m.payload(brightness: 1, seconds: 1.5, fade: true))
        XCTAssertEqual(bytes[0], 1)
        XCTAssertEqual(bytes[10], 0x11)
        XCTAssertEqual(bytes[12], 15)
    }

    func testRotation() {
        XCTAssertEqual(NuimoDevice.rotation([0x10, 0x00]), 16)
        XCTAssertEqual(NuimoDevice.rotation([0xF0, 0xFF]), -16)
        XCTAssertNil(NuimoDevice.rotation([0, 0]))
        XCTAssertNil(NuimoDevice.rotation([1]))
    }

    func testEveryTouchCodeHasItsOwnGesture() {
        XCTAssertEqual(Set(NuimoDevice.swipeGestures.keys), Set(0...11))
        XCTAssertEqual(Set(NuimoDevice.swipeGestures.values).count, 12)
        XCTAssertEqual(NuimoDevice.swipeGestures[0], .swipeLeft)
        XCTAssertEqual(NuimoDevice.swipeGestures[7], .touchBottom)
    }

    func testOldConfigKeepsItsMappingsAndGetsKeepAwake() throws {
        let json = #"{"profiles":[{"id":"default","name":"Default","gestures":{"press":{"kind":"missionControl","text":""}}}]}"#
        let config = try JSONDecoder().decode(Config.self, from: Data(json.utf8))
        XCTAssertTrue(config.keepAwake)
        XCTAssertTrue(config.screenDisplay)
        XCTAssertEqual(config.profiles[0].action(for: .press).kind, .missionControl)
    }

    func testMappingsFallBackToDefaultAndSettingIsSaved() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: dir) }
        let store = ConfigStore(directory: dir)
        store.addProfile(bundleID: "test.app", name: "Test")
        XCTAssertEqual(store.action(for: .press, bundleID: "test.app").kind, .playPause)
        XCTAssertEqual(store.dial(bundleID: "test.app").kind, .volume)
        store.config.profiles[store.config.profiles.count - 1].gestures["press"] = Action(kind: .showDesktop)
        XCTAssertEqual(store.action(for: .press, bundleID: "test.app").kind, .showDesktop)
        XCTAssertEqual(store.action(for: .press, bundleID: "other.app").kind, .playPause)

        store.config.keepAwake = false
        XCTAssertFalse(ConfigStore(directory: dir).config.keepAwake)
    }

    func testOnlyKnownMeetingServicesAreOpened() {
        for bad in ["https://evil.example/zoom.us", "https://zoom.us.evil.example/j/1", "https://notzoom.us/j/1",
                    "https://zoom.us@evil.example/", "http://zoom.us/j/1", "file:///Applications/zoom.us.app"] {
            XCTAssertNil(MeetingWatcher.meetingURL(in: [bad]), bad)
        }
        XCTAssertEqual(MeetingWatcher.meetingURL(in: ["Agenda https://evil.example/zoom.us", "Join <https://us02web.zoom.us/j/1?pwd=a>"])?.absoluteString,
                       "https://us02web.zoom.us/j/1?pwd=a")
        XCTAssertNotNil(MeetingWatcher.meetingURL(in: ["https://meet.google.com/abc-defg-hij"]))
    }

    func testRingStaysOnTheEdgeForAnyTurn() {
        XCTAssertTrue(LEDMatrix.ring(0).bits[4])
        XCTAssertTrue(LEDMatrix.ring(0.25).bits[4 * 9 + 8])
        XCTAssertTrue(LEDMatrix.ring(-0.25).bits[4 * 9])
        for step in -200...200 {
            XCTAssertTrue((1...3).contains(LEDMatrix.ring(Double(step) / 100).bits.filter { $0 }.count))
        }
    }

    /// macOS stores Control-arrow as control + fn, and ignores it without the fn mark.
    func testArrowKeysCarryTheFnMark() {
        let right = SystemActions.eventFlags(for: KeyCombo(keyCode: 124, modifiers: .control, key: "→"))
        XCTAssertEqual(right, [.maskControl, .maskSecondaryFn, .maskNumericPad])
        XCTAssertEqual(SystemActions.eventFlags(for: KeyCombo(keyCode: 96, key: "F5")), .maskSecondaryFn)
        XCTAssertEqual(SystemActions.eventFlags(for: KeyCombo(keyCode: 6, modifiers: .command, key: "Z")), .maskCommand)
    }

    func testHoverAndWavesAreOnByDefault() throws {
        XCTAssertTrue(Config.starter.hoverEnabled)
        let profile = Config.starter.profiles[0]
        XCTAssertEqual(profile.action(for: .flyLeft).kind, .spaceLeft)
        XCTAssertEqual(profile.action(for: .flyRight).kind, .spaceRight)
        let old = #"{"profiles":[],"hoverNeedsSwitchingOn":true}"#
        XCTAssertTrue(try JSONDecoder().decode(Config.self, from: Data(old.utf8)).hoverEnabled)
    }

    func testEveryGestureIsOnOnePartOfTheDrawing() {
        let all = NuimoPart.allCases.flatMap(\.gestures)
        XCTAssertEqual(all.count, Gesture.allCases.count)
        XCTAssertEqual(Set(all), Set(Gesture.allCases))
    }

    func testClickingTheDrawingFindsThePart() {
        let rect = CGRect(x: 0, y: 0, width: 200, height: 200)
        func part(_ x: CGFloat, _ y: CGFloat) -> NuimoPart? { NuimoPart.at(CGPoint(x: 100 + x, y: 100 + y), in: rect) }
        XCTAssertEqual(part(0, 0), .centre)
        XCTAssertEqual(part(-88, 0), .ring)
        XCTAssertEqual(part(-65, 0), .left)
        XCTAssertEqual(part(65, 0), .right)
        XCTAssertEqual(part(0, 65), .bottom)
        XCTAssertEqual(part(20, -60), .top)
        XCTAssertEqual(part(0, -50), .sensor)
        XCTAssertEqual(part(-40, 0), .swipe)
        XCTAssertNil(part(98, 98))
    }

    func testMarkersPointAtTheirOwnPart() {
        let rect = CGRect(x: -200, y: -200, width: 400, height: 400)
        for part in NuimoPart.allCases {
            let m = NuimoMap.marker(part)
            XCTAssertEqual(NuimoPart.at(CGPoint(x: m.x * 200, y: m.y * 200), in: rect), part)
        }
    }

    func testRemovedActionReadsAsNoneAndKeepsTheRest() throws {
        let json = #"{"profiles":[{"id":"default","name":"Default","gestures":{"longTouchLeft":{"kind":"toggleHover","text":""},"press":{"kind":"playPause","text":""}}}]}"#
        let profile = try JSONDecoder().decode(Config.self, from: Data(json.utf8)).profiles[0]
        XCTAssertEqual(profile.action(for: .longTouchLeft).kind, .none)
        XCTAssertEqual(profile.action(for: .press).kind, .playPause)
    }

    func testUnassignedTouchLightsItsOwnSide() {
        XCTAssertTrue(LEDMatrix.side(.touchLeft).bits[36])
        XCTAssertFalse(LEDMatrix.side(.touchLeft).bits[44])
        XCTAssertTrue(LEDMatrix.side(.longTouchRight).bits[44])
        XCTAssertTrue(LEDMatrix.side(.longTouchTop).bits[4])
        XCTAssertTrue(LEDMatrix.side(.touchBottom).bits[76])
    }

    func testKeepAwakePausesOnlyWhenBothAreUnused() {
        XCTAssertTrue(KeepAwake.isPaused(macIdle: 300, nuimoIdle: 900))
        XCTAssertFalse(KeepAwake.isPaused(macIdle: 3, nuimoIdle: 900))
        XCTAssertFalse(KeepAwake.isPaused(macIdle: 900, nuimoIdle: 3))
        XCTAssertGreaterThanOrEqual(KeepAwake.macIdle, 0)
    }

    func testOnlyTheKnownNuimoIsTrusted() {
        let mine = UUID()
        XCTAssertTrue(NuimoDevice.isTrusted(mine, known: nil))
        XCTAssertTrue(NuimoDevice.isTrusted(mine, known: mine.uuidString))
        XCTAssertFalse(NuimoDevice.isTrusted(UUID(), known: mine.uuidString))
    }

    func testOnlyOwnOrAcceptedMeetingsAreJoined() {
        XCTAssertTrue(MeetingWatcher.mayJoin(status: nil, isOrganizer: false, hasAttendees: false))
        XCTAssertTrue(MeetingWatcher.mayJoin(status: .accepted, isOrganizer: false, hasAttendees: true))
        XCTAssertTrue(MeetingWatcher.mayJoin(status: .pending, isOrganizer: true, hasAttendees: true))
        XCTAssertFalse(MeetingWatcher.mayJoin(status: .pending, isOrganizer: false, hasAttendees: true))
        XCTAssertFalse(MeetingWatcher.mayJoin(status: .tentative, isOrganizer: false, hasAttendees: true))
        XCTAssertFalse(MeetingWatcher.mayJoin(status: nil, isOrganizer: false, hasAttendees: true))
    }
}
