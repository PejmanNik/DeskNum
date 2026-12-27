import Foundation

/// Keyboard order: 1-9, 0, a-z. A Space number in the code is an index into this
/// list, so index 0 is the Space "1".
let spaceKeys = Array("1234567890abcdefghijklmnopqrstuvwxyz").map(String.init)

func after(_ seconds: Double, _ block: @escaping () -> Void) {
    DispatchQueue.main.asyncAfter(deadline: .now() + seconds, execute: block)
}

/// Runs `test` now and then every `interval` until it returns true or `timeout`
/// ends. Then calls `done` with the last result.
func pollUntil(every interval: Double, timeout: Double, _ test: @escaping () -> Bool,
               done: @escaping (Bool) -> Void) {
    if test() { return done(true) }
    if timeout <= 0 { return done(false) }
    after(interval) { pollUntil(every: interval, timeout: timeout - interval, test, done: done) }
}
