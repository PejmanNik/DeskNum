import CoreGraphics
import Foundation

/// Switches Spaces with Dock swipes. One switch runs at a time. A request during
/// a switch only replaces `wanted`, so the last one wins. The 30 ms timer lives
/// only while a switch runs.
enum SpaceSwitcher {
    private static let interval = 0.03

    private(set) static var isBusy = false
    private static var wanted: UInt64 = 0             // final target
    private static var done: (() -> Void)?            // runs when `wanted` is reached
    private static var rounds = 0
    private static var idleSince = 0.0
    private static var cursor: CGPoint?               // place to restore after a warp
    private static var direction = 1.0                // flips when the Dock moves the wrong way

    /// Swipes that the Dock works on now.
    private struct Flight {
        let target: UInt64
        let start: Int
        let deadline: Double
        var last: Int
        var stable = 0
    }
    private static var flight: Flight?

    static func go(to space: UInt64, done: (() -> Void)? = nil) {
        wanted = space
        self.done = done
        guard !isBusy else { return }
        isBusy = true
        flight = nil
        rounds = 0
        idleSince = CFAbsoluteTimeGetCurrent()
        poll()
    }

    private static func finish(_ reached: Bool) {
        if let cursor { warp(to: cursor) }
        cursor = nil
        let done = self.done
        self.done = nil
        isBusy = false
        if reached { done?() } else { NSLog("DeskNum: the Space switch failed") }
    }

    private static func poll() {
        let spaces = Spaces.read()
        let now = CFAbsoluteTimeGetCurrent()
        guard let target = spaces.space(id: flight?.target ?? wanted),
              let visible = spaces.visible(onDisplay: target.display) else { return finish(false) }
        let from = visible.position, to = target.position
        let display = spaces.displays[target.display]
        let animating = SkyLight.isAnimating(display: display)

        if var current = flight {
            if from == to {
                rounds = 0
            } else {
                // A burst reports every hop as current. Judge it only at rest.
                current.stable = !animating && from == current.last ? current.stable + 1 : 0
                current.last = from
                flight = current
                let atRest = now >= current.deadline && current.stable >= 10
                if !atRest, now < current.deadline + 3 { return after(interval, poll) }
                if from != current.start, (from > current.start) != (to > current.start) { direction = -direction }
            }
            flight = nil
            idleSince = now
            return poll()  // `wanted` can be another Space now
        }

        if from == to { return finish(true) }
        if rounds >= 2 { return finish(false) }
        if animating, now < idleSince + 0.6 { return after(interval, poll) }

        if spaces.displays.count > 1, let id = displayID(display) { moveCursor(to: id) }
        let steps = abs(to - from)
        let sign = (naturalScrolling() ? -1.0 : 1.0) * (to > from ? 1 : -1) * direction
        guard DockSwipe.post(steps: steps, sign: sign) else { return finish(false) }
        flight = Flight(target: wanted, start: from, deadline: now + max(0.6, 0.3 + 0.25 * Double(steps)), last: from)
        rounds += 1
        after(interval, poll)
    }

    private static func naturalScrolling() -> Bool {
        CFPreferencesAppSynchronize(kCFPreferencesAnyApplication)
        return CFPreferencesCopyAppValue("com.apple.swipescrolldirection" as CFString,
                                         kCFPreferencesAnyApplication) as? Bool ?? true
    }

    /// The Dock swipes the display under the cursor. Puts the cursor there.
    private static func moveCursor(to display: CGDirectDisplayID) {
        guard let here = CGEvent(source: nil)?.location else { return }
        var under: CGDirectDisplayID = 0, count: UInt32 = 0
        CGGetDisplaysWithPoint(here, 1, &under, &count)
        if count > 0, under == display { return }
        if cursor == nil { cursor = here }
        let bounds = CGDisplayBounds(display)
        warp(to: CGPoint(x: bounds.midX, y: bounds.midY))
    }

    private static func warp(to point: CGPoint) {
        CGWarpMouseCursorPosition(point)
        CGAssociateMouseAndMouseCursorPosition(1)
    }
}
