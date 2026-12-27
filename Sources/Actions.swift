import AppKit

/// What the shortcuts and the menu do.
enum Actions {
    static var config = Config("")

    static func goToSpace(_ number: Int) {
        if MissionControl.isBusy {
            MissionControl.queued = { goToSpace(number) }
            return
        }
        let spaces = Spaces.read()
        guard let current = spaces.current, let target = spaces.space(number: number) else { return }
        // macOS moves the focus on the same display, not to another display.
        let otherDisplay = target.display != current.display
        SpaceSwitcher.go(to: target.id, done: otherDisplay ? { Window.focusFront(on: target.id) } : nil)
    }

    static func moveFocusedWindow(to number: Int) {
        if MissionControl.isBusy {
            MissionControl.queued = { moveFocusedWindow(to: number) }
            return
        }
        guard let window = Window.focused() else { return NSSound.beep() }
        let home = SkyLight.spaces(ofWindow: window.id)
        let spaces = Spaces.read()
        // Not a window on all Spaces.
        guard home.count == 1, let source = spaces.space(id: home[0]) else { return NSSound.beep() }
        let target = spaces.space(number: number)
        if target?.id == source.id { return }
        // A fullscreen app owns its Space: never move a window into or out of one.
        guard source.isDesktop, target?.isDesktop != false else { return NSSound.beep() }

        if let target {
            move(window, from: source.id, to: target.id)
        } else {
            MissionControl.createSpace(number: number, on: spaces.displays[source.display]) { created in
                if let created { move(window, from: source.id, to: created) } else { NSSound.beep() }
            }
        }
    }

    private static func move(_ window: Window, from source: UInt64, to target: UInt64) {
        guard SkyLight.move(window: window.id, to: target) else { return NSSound.beep() }
        // The move is only queued. Wait until it lands.
        pollUntil(every: 0.03, timeout: 0.8, { SkyLight.spaces(ofWindow: window.id).contains(target) }) { moved in
            guard moved else {
                NSLog("DeskNum: the window did not move")
                return NSSound.beep()
            }
            if config.removeEmpty { MissionControl.markIfEmptied(source, moved: window.id) }
            guard config.follow else {
                return Window.focusFront(on: source, except: window.id)  // else keys still go to the moved window
            }
            SpaceSwitcher.go(to: target) {
                window.focus()
                MissionControl.removeEmptied {
                    if MissionControl.queued == nil { window.holdFocus() }
                }
            }
        }
    }
}
