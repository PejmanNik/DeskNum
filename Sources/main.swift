// DeskNum: shows the number of the current Space (0-9, a-z) in the menu bar.
// Hotkeys switch to a Space, or take the focused window there. A move to a
// number without a Space creates the Space. A Space that loses its last window
// this way is removed.å
//
// Private-API usage (SkyLight, Dock swipe payload, bridged window move, Mission
// Control tree)

import AppKit

guard SkyLight.isUsable else {
    NSLog("DeskNum: SkyLight is not usable on this macOS version")
    exit(1)
}
let app = App()
NSApplication.shared.setActivationPolicy(.accessory)
NSApplication.shared.delegate = app
NSApplication.shared.run()
