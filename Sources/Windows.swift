import AppKit

extension AXUIElement {
    /// Element of an app. A hung app must not hang us, so requests time out.
    static func app(_ pid: pid_t) -> AXUIElement {
        let element = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(element, 0.5)
        return element
    }

    func attribute(_ name: String) -> CFTypeRef? {
        var value: CFTypeRef?
        return AXUIElementCopyAttributeValue(self, name as CFString, &value) == .success ? value : nil
    }

    /// Nil when the app gives no answer.
    func elements(_ name: String) -> [AXUIElement]? { attribute(name) as? [AXUIElement] }

    var identifier: String? { attribute("AXIdentifier") as? String }

    func perform(_ action: String) -> Bool { AXUIElementPerformAction(self, action as CFString) == .success }
}

/// One window of another app.
struct Window {
    let id: CGWindowID
    let pid: pid_t
    let element: AXUIElement

    /// Focused window of the frontmost app.
    static func focused() -> Window? {
        guard let pid = NSWorkspace.shared.frontmostApplication?.processIdentifier, pid > 0,
              let value = AXUIElement.app(pid).attribute(kAXFocusedWindowAttribute),
              CFGetTypeID(value) == AXUIElementGetTypeID() else { return nil }
        let element = value as! AXUIElement
        let id = SkyLight.windowID(element)
        return id == 0 ? nil : Window(id: id, pid: pid, element: element)
    }

    func focus() {
        AXUIElementSetAttributeValue(element, kAXMainAttribute as CFString, kCFBooleanTrue)
        _ = element.perform(kAXRaiseAction)
        if !SkyLight.setFront(pid: pid, window: id) {
            AXUIElementSetAttributeValue(.app(pid), kAXFrontmostAttribute as CFString, kCFBooleanTrue)
        }
    }

    /// Focuses the window after a Space switch. Just after the switch, macOS can
    /// bring forward an app that was on the Space already. So this watches for
    /// 2 s. It takes the focus back only after 0.3 s: an app with several
    /// processes (Steam) passes the focus around first and answers a faster
    /// retry. At most 2 retries, so the user can still click another window.
    func holdFocus() {
        var lost = 0, retries = 0
        focus()
        pollUntil(every: 0.05, timeout: 2, {
            if SpaceSwitcher.isBusy { return true }  // a newer switch wins
            lost = Window.focused()?.id == id ? 0 : lost + 1
            if lost < 6 { return false }
            lost = 0
            focus()
            retries += 1
            return retries == 2
        }, done: { _ in })
    }

    /// Focuses the front window of a visible Space.
    static func focusFront(on space: UInt64, except: CGWindowID = 0) {
        for info in WindowInfo.list(.optionOnScreenOnly)
        where info.id != except && SkyLight.spaces(ofWindow: info.id).contains(space) {
            let windows = AXUIElement.app(info.pid).elements(kAXWindowsAttribute) ?? []
            if let element = windows.first(where: { SkyLight.windowID($0) == info.id }) {
                return Window(id: info.id, pid: info.pid, element: element).focus()
            }
        }
    }
}

/// A normal (layer 0) window as the WindowServer lists it.
struct WindowInfo {
    let id: CGWindowID
    let pid: pid_t
    let size: CGSize
    let alpha: Double
    let isOnScreen: Bool

    /// Front to back.
    static func list(_ option: CGWindowListOption) -> [WindowInfo] {
        let list = CGWindowListCopyWindowInfo([option, .excludeDesktopElements], kCGNullWindowID) as? [[CFString: Any]] ?? []
        return list.compactMap { info in
            guard info[kCGWindowLayer] as? Int == 0, let id = info[kCGWindowNumber] as? CGWindowID,
                  let pid = info[kCGWindowOwnerPID] as? pid_t else { return nil }
            let bounds = (info[kCGWindowBounds] as? NSDictionary).flatMap { CGRect(dictionaryRepresentation: $0) }
            return WindowInfo(id: id, pid: pid, size: bounds?.size ?? .zero, alpha: info[kCGWindowAlpha] as? Double ?? 1,
                              isOnScreen: info[kCGWindowIsOnscreen] as? Bool ?? false)
        }
    }

    /// Windows on `space` that can be real ones. Some are leftovers: apps keep
    /// closed windows and popups around. A window on all Spaces does not count.
    static func on(space: UInt64) -> [WindowInfo] {
        let overlays = ["com.apple.WindowManager", "com.apple.dock"]
        return list(.optionAll).filter {
            guard $0.alpha > 0, SkyLight.spaces(ofWindow: $0.id) == [space] else { return false }
            let owner = NSRunningApplication(processIdentifier: $0.pid)?.bundleIdentifier
            return !overlays.contains(owner ?? "")
        }
    }

    /// Names of the apps with a window on each Space, front to back.
    static func appsBySpace() -> [UInt64: [String]] {
        var result: [UInt64: [String]] = [:]
        var names: [pid_t: String] = [:]  // "" for a background app
        // Skip menus, panels, and the invisible helper windows of many apps.
        for info in list(.optionAll) where info.alpha > 0 && info.size.width >= 100 && info.size.height >= 100 {
            if names[info.pid] == nil {
                let app = NSRunningApplication(processIdentifier: info.pid)
                names[info.pid] = app?.activationPolicy == .regular ? app?.localizedName ?? "" : ""
            }
            guard let name = names[info.pid], !name.isEmpty else { continue }
            for space in SkyLight.spaces(ofWindow: info.id) where !result[space, default: []].contains(name) {
                result[space, default: []].append(name)
            }
        }
        return result
    }
}
