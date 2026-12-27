import AppKit
import Carbon.HIToolbox
import ServiceManagement
import UniformTypeIdentifiers

private func hasAccessibility(prompt: Bool = false) -> Bool {
    AXIsProcessTrustedWithOptions([kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: prompt] as CFDictionary)
}

final class App: NSObject, NSApplicationDelegate, NSMenuDelegate {
    private static let hotKeySignature: OSType = 0x444E_554D  // "DNUM"
    private static weak var shared: App?

    private struct HotKey: Hashable {
        let action: Action
        let number: Int
    }

    private var item: NSStatusItem?
    private var shown: String?
    private var hotKeys: [HotKey: [EventHotKeyRef]] = [:]
    private var failed: Set<HotKey> = []

    func applicationDidFinishLaunching(_ notification: Notification) {
        App.shared = self
        item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        item?.menu = NSMenu()
        item?.menu?.delegate = self
        installHotKeyHandler()

        let center = NSWorkspace.shared.notificationCenter
        center.addObserver(self, selector: #selector(spaceDidChange), name: NSWorkspace.activeSpaceDidChangeNotification, object: nil)
        // The active display can change without a Space change.
        center.addObserver(self, selector: #selector(refresh), name: NSWorkspace.didActivateApplicationNotification, object: nil)
        SkyLight.observeSpaceList { _, _, _, _, _ in DispatchQueue.main.async { App.shared?.refresh() } }

        Config.ensureFile()
        loadConfig()
        Config.watch { [weak self] in self?.loadConfig() }
        _ = hasAccessibility(prompt: true)
    }

    func applicationDidChangeScreenParameters(_ notification: Notification) { refresh() }

    private func loadConfig() {
        Actions.config = Config.load()
        for key in hotKeys.keys { unbind(key) }
        failed = []
        refresh()
    }

    @objc func spaceDidChange() {
        refresh()
        // An emptied Space that was still visible after the move can go now.
        guard MissionControl.emptied != nil else { return }
        after(0.5) {
            if !SpaceSwitcher.isBusy, !MissionControl.isBusy, Actions.config.removeEmpty { MissionControl.removeEmptied {} }
        }
    }

    @objc private func refresh() {
        let spaces = Spaces.read()
        bindHotKeys(spaces)
        let key = spaces.current?.number.map { spaceKeys[$0] } ?? "questionmark"
        guard key != shown else { return }
        shown = key
        item?.button?.image = NSImage(systemSymbolName: key + ".square.fill", accessibilityDescription: "Space " + key)
    }

    // MARK: Hotkeys

    private func installHotKeyHandler() {
        var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        InstallEventHandler(GetEventDispatcherTarget(), { _, event, _ in
            var id = EventHotKeyID()
            guard GetEventParameter(event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID), nil,
                                    MemoryLayout<EventHotKeyID>.size, nil, &id) == noErr,
                  let action = Action(rawValue: Int(id.id >> 8)) else { return OSStatus(eventNotHandledErr) }
            App.run(action, Int(id.id & 0xFF))
            return noErr
        }, 1, &spec, nil, nil)
    }

    private static func run(_ action: Action, _ number: Int) {
        guard hasAccessibility() else {
            _ = hasAccessibility(prompt: true)
            return
        }
        switch action {
        case .switchTo: Actions.goToSpace(number)
        case .move: Actions.moveFocusedWindow(to: number)
        }
    }

    private func unbind(_ key: HotKey) {
        hotKeys.removeValue(forKey: key)?.forEach { UnregisterEventHotKey($0) }
        failed.remove(key)
    }

    /// Takes a "switch" key only while it has a Space to go to. Without one, the
    /// key still types its character.
    private func bindHotKeys(_ spaces: Spaces) {
        let existing = Set(spaces.list.compactMap(\.number))
        for action in Action.allCases {
            for number in spaceKeys.indices {
                let key = HotKey(action: action, number: number)
                guard action == .move || existing.contains(number) else {
                    unbind(key)
                    continue
                }
                if hotKeys[key] != nil || failed.contains(key) { continue }
                let shortcut = Actions.config.shortcut(action, number)
                let id = EventHotKeyID(signature: Self.hotKeySignature, id: UInt32(action.rawValue << 8 | number))
                for code in [shortcut.code, shortcut.keypadCode].compactMap({ $0 }) {
                    var ref: EventHotKeyRef?
                    if RegisterEventHotKey(code, shortcut.modifiers, id, GetEventDispatcherTarget(), 0, &ref) == noErr, let ref {
                        hotKeys[key, default: []].append(ref)
                    } else {
                        failed.insert(key)
                    }
                }
            }
        }
    }

    // MARK: Menu

    /// Rebuilds the menu each time it opens, so nothing has to track windows.
    func menuNeedsUpdate(_ menu: NSMenu) {
        refresh()
        menu.removeAllItems()

        let spaces = Spaces.read()
        let apps = WindowInfo.appsBySpace()
        for number in spaceKeys.indices {
            guard let space = spaces.space(number: number) else { continue }
            let names = apps[space.id] ?? []
            let text = names.isEmpty ? (space.isDesktop ? "Empty" : "Fullscreen")
                : names.prefix(3).joined(separator: ", ") + (names.count > 3 ? "…" : "")
            let item = add("\(spaceKeys[number].uppercased())   \(text)", #selector(chooseSpace), to: menu)
            item.tag = number
            item.state = space.id == spaces.current?.id ? .on : .off
            if hotKeys[HotKey(action: .switchTo, number: number)] != nil {
                let shortcut = Actions.config.shortcut(.switchTo, number)
                item.keyEquivalent = shortcut.symbol
                item.keyEquivalentModifierMask = shortcut.modifierFlags
            }
        }

        menu.addItem(.separator())
        let conflicts = failed.map { "Shortcut in use already: \($0.action.name) \(spaceKeys[$0.number])" }.sorted()
        for problem in (Actions.config.errors + conflicts).prefix(5) { add("⚠️ " + problem, #selector(openConfig), to: menu) }
        if !hasAccessibility() { add("Grant Accessibility Access…", #selector(grantAccess), to: menu) }
        add("Config…", #selector(openConfig), to: menu)
        add("Start at Login", #selector(toggleLogin), to: menu).state = SMAppService.mainApp.status == .enabled ? .on : .off
        menu.addItem(.separator())
        menu.addItem(withTitle: "Quit DeskNum", action: #selector(NSApplication.terminate), keyEquivalent: "")
    }

    @discardableResult
    private func add(_ title: String, _ action: Selector, to menu: NSMenu) -> NSMenuItem {
        let item = menu.addItem(withTitle: title, action: action, keyEquivalent: "")
        item.target = self
        return item
    }

    @objc private func chooseSpace(_ item: NSMenuItem) { App.run(.switchTo, item.tag) }

    /// Opens the config in the default text editor.
    @objc private func openConfig() {
        Config.ensureFile()
        let editor = NSWorkspace.shared.urlForApplication(toOpen: .plainText)
            ?? URL(fileURLWithPath: "/System/Applications/TextEdit.app")
        NSWorkspace.shared.open([URL(fileURLWithPath: Config.path)], withApplicationAt: editor,
                                configuration: NSWorkspace.OpenConfiguration())
    }

    @objc private func grantAccess() {
        _ = hasAccessibility(prompt: true)
        NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility")!)
    }

    @objc private func toggleLogin() {
        let service = SMAppService.mainApp
        do {
            if service.status == .enabled { try service.unregister() } else { try service.register() }
        } catch {
            NSLog("DeskNum: login item: %@", "\(error)")
        }
        if service.status == .requiresApproval { SMAppService.openSystemSettingsLoginItems() }
    }
}
