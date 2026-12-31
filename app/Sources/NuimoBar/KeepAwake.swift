import CoreGraphics
import Foundation

/// The Nuimo powers its dial down after a while without input, and turning it cannot
/// wake it. Any LED frame does, so a blank one is sent regularly.
/// Approach from nuimo-mac by Sebastian Patino-Lang, see THIRD_PARTY.md.
enum KeepAwake {
    /// The firmware's sleep timer is 10 s on hardware 1.4 and 3 min before that. Frames wake
    /// a sleeping dial but do not extend the timer, so the interval is the longest dead gap.
    static func interval(hardware: String?) -> TimeInterval {
        hardware?.hasPrefix("1.4") == true ? 2 : 20
    }

    /// When the next blank frame is due: never while a picture is still being shown.
    static func due(lastWrite: Date, shownUntil: Date, hardware: String?) -> Date {
        max(lastWrite.addingTimeInterval(interval(hardware: hardware)), shownUntil)
    }

    /// Lets the dial sleep once neither the Mac nor the Nuimo has been used for five minutes.
    static func isPaused(macIdle: TimeInterval, nuimoIdle: TimeInterval) -> Bool {
        min(macIdle, nuimoIdle) >= 300
    }

    /// Seconds since the keyboard, mouse or trackpad was used. Keys this app sends do not count.
    static var macIdle: TimeInterval {
        // ~0 is kCGAnyInputEventType, which Swift does not import.
        CGEventSource.secondsSinceLastEventType(.hidSystemState, eventType: CGEventType(rawValue: ~0)!)
    }
}
