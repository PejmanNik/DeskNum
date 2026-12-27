// Logic tests. They need no permission and change nothing: ./build.sh test
import Carbon.HIToolbox
import Foundation

var failures = 0
func check(_ ok: Bool, _ what: String, line: Int = #line) {
    if !ok { failures += 1; print("FAIL line \(line): \(what)") }
}
let option = UInt32(optionKey), shift = UInt32(shiftKey), control = UInt32(controlKey), command = UInt32(cmdKey)

var c = Config(Config.defaultText)
check(c.errors.isEmpty && c.follow && c.removeEmpty, "default file")
check(c.shortcut(.switchTo, 2) == Shortcut(code: 0x14, modifiers: option, symbol: "3"), "switch 3")
check(c.shortcut(.move, 35) == Shortcut(code: 0x06, modifiers: option | shift, symbol: "z"), "move z")
check(c.shortcut(.switchTo, 0) == Shortcut(code: 0x12, modifiers: option, symbol: "1"), "the first Space is 1")
check(c.shortcut(.switchTo, 9) == Shortcut(code: 0x1D, modifiers: option, symbol: "0"), "0 comes after 9")
check(c.shortcut(.switchTo, 2).keypadCode == 0x55 && c.shortcut(.switchTo, 9).keypadCode == 0x52, "number pad")
check(c.shortcut(.switchTo, 10).keypadCode == nil, "no number pad for letters")

c = Config("Switch = CMD+alt+*  # c\r\nmove = ctrl + *\nfollow = no\nremove-empty=no")
check(c.errors.isEmpty, "\(c.errors)")
check(c.shortcut(.switchTo, 2).modifiers == command | option && c.shortcut(.move, 2).modifiers == control, "modifiers")
check(!c.follow && !c.removeEmpty, "flags")

c = Config("foo = 1\nswitch = option\nswitch 1 = option+*\nswitch = hyper+*\nmove = none\njunk\nfollow = maybe\nswitch = ")
check(c.errors.count == 8 && c.errors[3] == "Config line 4: unknown modifier \"hyper\"", "\(c.errors)")
check(c.shortcut(.switchTo, 1).modifiers == option && c.shortcut(.move, 1).modifiers == option | shift, "bad lines keep the defaults")

func assign(_ keys: [String], _ old: [String: Int] = [:], _ reserved: Int? = nil) -> [String: Int] {
    SpaceNumbers.assign(keys: keys, old: old, reserved: reserved)
}
check(assign(["a", "b", "c"]) == ["a": 0, "b": 1, "c": 2], "first run")
check(assign(["a", "b", "d"], ["a": 0, "b": 1], 7)["d"] == 7, "reserved number")
check(assign(["d", "a", "c", "e"], ["a": 0, "b": 1, "c": 2, "d": 7]) == ["d": 7, "a": 0, "c": 2, "e": 1], "reorder, removal, reuse")
check(assign((0..<40).map(String.init)).count == 36, "more Spaces than numbers")
check(assign(["a", "b"], ["a": 5, "b": 5]).count == 2 && assign(["a"], ["a": 99]) == ["a": 0], "damaged map")

for phase in DockSwipe.Phase.allCases {
    check(DockSwipe.payload(phase, sign: 1, timestamp: 1).count == (phase == .ended ? 96 : 68), "payload size")
    check(DockSwipe.event(phase, sign: -1) != nil, "swipe event")
}

print(failures == 0 ? "All tests passed" : "\(failures) failed")
exit(failures == 0 ? 0 : 1)
