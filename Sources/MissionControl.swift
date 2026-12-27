import AppKit
import Carbon.HIToolbox

/// Only Mission Control can create or remove a desktop. So: open it, use its
/// buttons through Accessibility, and close it again.
enum MissionControl {
    private(set) static var isBusy = false
    /// The last key press while busy. Runs at the end.
    static var queued: (() -> Void)?

    /// The "mc.display" groups of WindowManager. Empty when Mission Control is closed.
    private static func displays() -> [AXUIElement] {
        guard let host = NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.WindowManager").first
        else { return [] }
        return (AXUIElement.app(host.processIdentifier).elements(kAXChildrenAttribute) ?? [])
            .filter { $0.identifier == "mc.display" }
    }

    private static func find(_ identifier: String, in root: AXUIElement, depth: Int = 4) -> AXUIElement? {
        for child in root.elements(kAXChildrenAttribute) ?? [] {
            if child.identifier == identifier { return child }
            if depth > 1, let hit = find(identifier, in: child, depth: depth - 1) { return hit }
        }
        return nil
    }

    private static func toggle() {
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.activates = false
        NSWorkspace.shared.openApplication(at: URL(fileURLWithPath: "/System/Applications/Mission Control.app"),
                                           configuration: configuration)
    }

    private static func close(seen: Bool, done: @escaping () -> Void) {
        // Never seen: it can be open in an unknown layout. A second toggle undoes the first.
        if !seen || !displays().isEmpty { toggle() }
        pollUntil(every: 0.03, timeout: 1, { displays().isEmpty }) { closed in
            if !closed {
                for down in [true, false] {
                    CGEvent(keyboardEventSource: nil, virtualKey: CGKeyCode(kVK_Escape), keyDown: down)?.post(tap: .cghidEventTap)
                }
            }
            after(0.3, done)  // the close animation
        }
    }

    /// Opens Mission Control and calls `act` with the group of `display` until it
    /// returns true. Then waits for `check`, closes Mission Control, and calls
    /// `done` with the result of `check`.
    private static func run(on display: String, act: @escaping (AXUIElement) -> Bool,
                            check: @escaping () -> Bool, done: @escaping (Bool) -> Void) {
        isBusy = true
        let wantedDisplay = Spaces.read().displays.count > 1 ? displayID(display) : nil  // nil: any
        let wasOpen = !displays().isEmpty
        if !wasOpen { toggle() }

        var seen = wasOpen
        pollUntil(every: 0.02, timeout: 3, {
            for group in displays() {
                seen = true
                if let wantedDisplay, group.attribute("AXDisplayID") as? UInt32 != wantedDisplay { continue }
                if act(group) { return true }
            }
            return false
        }) { acted in
            pollUntil(every: 0.03, timeout: acted ? 2 : 0, check) { ok in
                if !ok { NSLog("DeskNum: Mission Control step failed (tree %d, action %d)", seen ? 1 : 0, acted ? 1 : 0) }
                let finish = {
                    isBusy = false
                    done(ok)
                    let next = queued
                    queued = nil
                    next?()
                }
                if wasOpen { finish() } else { close(seen: seen, done: finish) }
            }
        }
    }

    /// Creates a desktop with our `number` at the end of `display`. Calls `done`
    /// with its ID, or with nil after a failure.
    static func createSpace(number: Int, on display: String, done: @escaping (UInt64?) -> Void) {
        SpaceNumbers.reserved = number
        let known = Set(Spaces.read().list.map(\.id))
        var created: UInt64?
        run(on: display, act: { group in
            find("mc.spaces.add", in: group)?.perform(kAXPressAction) ?? false
        }, check: {
            created = Spaces.read().list.last { $0.isDesktop && !known.contains($0.id) }?.id
            return created != nil
        }, done: { _ in
            SpaceNumbers.reserved = nil
            done(created)
        })
    }

    // MARK: Removal of an emptied Space

    /// The Space that lost its last window, until it is removed. It has to wait
    /// while it is visible. `leftovers` are the windows on it that do not count.
    private(set) static var emptied: (space: UInt64, leftovers: Set<CGWindowID>)?

    /// Marks `space` for removal when no window except `moved` is left. Call it
    /// while the Space is visible: then every real window is either on screen, or
    /// minimized or hidden, and its app still lists it.
    static func markIfEmptied(_ id: UInt64, moved: CGWindowID) {
        let spaces = Spaces.read()
        guard let space = spaces.space(id: id), space.isVisible, space.isDesktop,
              spaces.on(display: space.display).first(where: \.isDesktop)?.id != id else { return }  // the first stays
        let windows = WindowInfo.on(space: id)
        for window in windows where window.id != moved {
            if window.isOnScreen { return }
            // No answer from the app: keep the Space.
            guard let listed = AXUIElement.app(window.pid).elements(kAXWindowsAttribute),
                  !listed.contains(where: { SkyLight.windowID($0) == window.id }) else { return }
        }
        emptied = (id, Set(windows.map(\.id)))
    }

    /// Removes the marked Space, unless it is visible or got a new window.
    static func removeEmptied(done: @escaping () -> Void) {
        let spaces = Spaces.read()
        guard let (id, leftovers) = emptied, spaces.space(id: id)?.isVisible != true else { return done() }
        emptied = nil
        let stillEmpty = { WindowInfo.on(space: id).allSatisfy { leftovers.contains($0.id) } }
        guard let space = spaces.space(id: id), stillEmpty() else { return done() }

        run(on: spaces.displays[space.display], act: { group in
            let now = Spaces.read()
            guard let space = now.space(id: id), !space.isVisible, stillEmpty(),
                  let thumbnails = find("mc.spaces.list", in: group)?.elements(kAXChildrenAttribute),
                  // Still filling: a position is not safe yet.
                  thumbnails.count == now.on(display: space.display).count else { return false }
            return thumbnails[space.position].perform("AXRemoveDesktop")
        }, check: {
            let now = Spaces.read()
            return !now.list.isEmpty && now.space(id: id) == nil
        }, done: { _ in done() })
    }
}
