import ApplicationServices
import Foundation

struct Space {
    let id: UInt64
    var number: Int?      // our number, or nil when all numbers are taken
    let display: Int      // index into Spaces.displays
    let position: Int     // Mission Control order on that display
    let isDesktop: Bool   // false for a fullscreen app
    let isVisible: Bool   // current Space of its display
}

/// Snapshot of all Spaces.
struct Spaces {
    private(set) var list: [Space] = []
    private(set) var displays: [String] = []
    /// Visible Space of the display with the active menu bar.
    private(set) var current: Space?

    func space(id: UInt64) -> Space? { list.first { $0.id == id } }
    func space(number: Int) -> Space? { list.first { $0.number == number } }
    func on(display: Int) -> [Space] { list.filter { $0.display == display } }
    func visible(onDisplay display: Int) -> Space? { list.first { $0.display == display && $0.isVisible } }

    static func read() -> Spaces {
        func id(_ space: Any?) -> UInt64 {
            let space = space as? [String: Any]
            return ((space?["ManagedSpaceID"] ?? space?["id64"]) as? NSNumber)?.uint64Value ?? 0
        }
        var result = Spaces()
        var keys: [String] = []
        for display in SkyLight.managedDisplaySpaces() {
            let visible = id(display["Current Space"])
            for (position, space) in (display["Spaces"] as? [[String: Any]] ?? []).enumerated() {
                let sid = id(space)
                let uuid = space["uuid"] as? String ?? ""  // empty for the first desktop
                keys.append(uuid.isEmpty ? "id-\(sid)" : uuid)
                result.list.append(Space(id: sid, number: nil, display: result.displays.count, position: position,
                                         isDesktop: (space["type"] as? NSNumber)?.intValue ?? 0 == 0,
                                         isVisible: sid == visible))
            }
            result.displays.append(display["Display Identifier"] as? String ?? "")
        }
        guard !keys.isEmpty else { return result }

        let numbers = SpaceNumbers.update(keys: keys)
        for i in keys.indices { result.list[i].number = numbers[keys[i]] }
        // Displays that share Spaces have one entry, "Main".
        let active = SkyLight.activeMenuBarDisplay().flatMap { result.displays.firstIndex(of: $0) } ?? 0
        result.current = result.visible(onDisplay: active)
        return result
    }
}

/// The map from macOS Spaces to our numbers. The key is the UUID of the Space,
/// so a Space keeps its number after a restart or a reorder.
enum SpaceNumbers {
    static let defaultsKey = "spaceNumbers"
    /// Number for the Space that MissionControl creates now.
    static var reserved: Int?
    private static var numbers = UserDefaults.standard.dictionary(forKey: defaultsKey) as? [String: Int] ?? [:]

    static func update(keys: [String]) -> [String: Int] {
        let updated = assign(keys: keys, old: numbers, reserved: reserved)
        if updated != numbers {
            numbers = updated
            UserDefaults.standard.set(updated, forKey: defaultsKey)
        }
        return updated
    }

    /// Keeps the number of each known Space and drops Spaces that are gone. A new
    /// Space gets `reserved` when that is free, else the lowest free number.
    static func assign(keys: [String], old: [String: Int], reserved: Int?) -> [String: Int] {
        var result: [String: Int] = [:]
        var free = Set(spaceKeys.indices)
        for key in keys {
            if let number = old[key], free.remove(number) != nil { result[key] = number }
        }
        for key in keys where result[key] == nil {
            guard let number = reserved.flatMap({ free.contains($0) ? $0 : nil }) ?? free.min() else { break }
            free.remove(number)
            result[key] = number
        }
        return result
    }
}

/// CGDirectDisplayID of a SkyLight display identifier. Nil for "Main".
func displayID(_ identifier: String) -> CGDirectDisplayID? {
    guard let uuid = CFUUIDCreateFromString(nil, identifier as CFString) else { return nil }
    let id = CGDisplayGetDisplayIDFromUUID(uuid)
    return id == 0 ? nil : id
}
