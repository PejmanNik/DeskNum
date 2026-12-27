import AppKit
import Carbon.HIToolbox

enum Action: Int, CaseIterable {
    case switchTo, move
    var name: String { self == .switchTo ? "switch" : "move" }
}

struct Shortcut: Equatable {
    var code: UInt32
    var modifiers: UInt32  // Carbon mask
    var symbol: String     // the number or letter of the Space

    /// The number pad key for a digit of the top row.
    var keypadCode: UInt32? {
        let codes = [kVK_ANSI_Keypad1, kVK_ANSI_Keypad2, kVK_ANSI_Keypad3, kVK_ANSI_Keypad4, kVK_ANSI_Keypad5,
                     kVK_ANSI_Keypad6, kVK_ANSI_Keypad7, kVK_ANSI_Keypad8, kVK_ANSI_Keypad9, kVK_ANSI_Keypad0]
        return spaceKeys.prefix(10).firstIndex(of: symbol).map { UInt32(codes[$0]) }
    }

    var modifierFlags: NSEvent.ModifierFlags {
        var flags: NSEvent.ModifierFlags = []
        if modifiers & UInt32(controlKey) != 0 { flags.insert(.control) }
        if modifiers & UInt32(optionKey) != 0 { flags.insert(.option) }
        if modifiers & UInt32(shiftKey) != 0 { flags.insert(.shift) }
        if modifiers & UInt32(cmdKey) != 0 { flags.insert(.command) }
        return flags
    }
}

struct ConfigError: Error {
    let text: String
    init(_ text: String) { self.text = text }
}

struct Config {
    /// Carbon masks. The key is always the number or letter of the Space.
    private(set) var switchModifiers = UInt32(optionKey)
    private(set) var moveModifiers = UInt32(optionKey | shiftKey)
    var follow = true
    var removeEmpty = true
    /// A bad line is skipped and reported here.
    var errors: [String] = []

    static let path = NSHomeDirectory() + "/.config/desknum/config"

    static let defaultText = """
        # DeskNum settings. A saved change applies at once.
        # Delete this file and restart DeskNum to get the defaults back.

        # Shortcuts. * is the number or letter of the Space (0-9, a-z).
        # Modifiers: option, shift, ctrl, cmd
        switch = option + *
        move = option + shift + *

        # After a window moves, go to its new Space with it.
        follow = yes

        # Remove a Space after its last window moves away. The first desktop stays.
        remove-empty = yes

        """

    func shortcut(_ action: Action, _ number: Int) -> Shortcut {
        Shortcut(code: UInt32(Self.keyCodes[number]), modifiers: action == .switchTo ? switchModifiers : moveModifiers,
                 symbol: spaceKeys[number])
    }

    // MARK: File

    static func load() -> Config {
        guard let text = try? String(contentsOfFile: path, encoding: .utf8) else {
            var config = Config("")
            config.errors = ["Config: cannot read the file, using the defaults"]
            return config
        }
        return Config(text)
    }

    /// Writes the default file when there is none.
    static func ensureFile() {
        guard !FileManager.default.fileExists(atPath: path) else { return }
        do {
            try FileManager.default.createDirectory(atPath: (path as NSString).deletingLastPathComponent,
                                                    withIntermediateDirectories: true)
            try defaultText.write(toFile: path, atomically: true, encoding: .utf8)
        } catch {
            NSLog("DeskNum: cannot write the config: %@", "\(error)")
        }
    }

    private static var onChange: (() -> Void)?

    /// Calls `change` after each save. Watches the folder: many editors replace
    /// the file when they save.
    static func watch(_ change: @escaping () -> Void) {
        onChange = change
        let folder = ((path as NSString).resolvingSymlinksInPath as NSString).deletingLastPathComponent
        guard let stream = FSEventStreamCreate(nil, { _, _, _, _, _, _ in Config.onChange?() }, nil, [folder] as CFArray,
                                               FSEventStreamEventId(kFSEventStreamEventIdSinceNow), 0.3,
                                               FSEventStreamCreateFlags(kFSEventStreamCreateFlagNone)) else { return }
        FSEventStreamSetDispatchQueue(stream, .main)
        FSEventStreamStart(stream)
    }

    // MARK: Parser

    init(_ text: String) {
        let lines = text.replacingOccurrences(of: "\r\n", with: "\n").components(separatedBy: "\n")
        for (index, raw) in lines.enumerated() {
            let line = Self.trim(raw.components(separatedBy: "#")[0]).lowercased()
            if line.isEmpty { continue }
            do {
                guard let equals = line.firstIndex(of: "=") else { throw ConfigError("expected name = value") }
                try apply(Self.trim(String(line[..<equals])), Self.trim(String(line[line.index(after: equals)...])))
            } catch {
                errors.append("Config line \(index + 1): \((error as? ConfigError)?.text ?? "\(error)")")
            }
        }
    }

    private static func trim(_ text: String) -> String { text.trimmingCharacters(in: .whitespacesAndNewlines) }

    private mutating func apply(_ name: String, _ value: String) throws {
        switch name {
        case "switch": switchModifiers = try Self.modifiers(value)
        case "move": moveModifiers = try Self.modifiers(value)
        case "follow": follow = try Self.flag(value)
        case "remove-empty": removeEmpty = try Self.flag(value)
        default: throw ConfigError("unknown setting \"\(name)\"")
        }
    }

    private static func flag(_ value: String) throws -> Bool {
        guard ["yes", "no"].contains(value) else { throw ConfigError("use yes or no") }
        return value == "yes"
    }

    /// Parses "option + shift + *".
    private static func modifiers(_ value: String) throws -> UInt32 {
        let parts = value.components(separatedBy: "+").map(trim)
        guard parts.last == "*" else { throw ConfigError("a shortcut must end with *") }
        return try parts.dropLast().reduce(0) { mask, name in
            guard let bit = modifierNames[name] else { throw ConfigError("unknown modifier \"\(name)\"") }
            return mask | UInt32(bit)
        }
    }

    private static let modifierNames = [
        "option": optionKey, "opt": optionKey, "alt": optionKey, "shift": shiftKey,
        "ctrl": controlKey, "control": controlKey, "cmd": cmdKey, "command": cmdKey,
    ]

    /// Physical key codes (US ANSI positions), in the order of `spaceKeys`.
    private static let keyCodes = [
        kVK_ANSI_1, kVK_ANSI_2, kVK_ANSI_3, kVK_ANSI_4, kVK_ANSI_5, kVK_ANSI_6, kVK_ANSI_7, kVK_ANSI_8, kVK_ANSI_9,
        kVK_ANSI_0, kVK_ANSI_A, kVK_ANSI_B, kVK_ANSI_C, kVK_ANSI_D, kVK_ANSI_E, kVK_ANSI_F, kVK_ANSI_G, kVK_ANSI_H,
        kVK_ANSI_I, kVK_ANSI_J, kVK_ANSI_K, kVK_ANSI_L, kVK_ANSI_M, kVK_ANSI_N, kVK_ANSI_O, kVK_ANSI_P, kVK_ANSI_Q,
        kVK_ANSI_R, kVK_ANSI_S, kVK_ANSI_T, kVK_ANSI_U, kVK_ANSI_V, kVK_ANSI_W, kVK_ANSI_X, kVK_ANSI_Y, kVK_ANSI_Z,
    ]
}
