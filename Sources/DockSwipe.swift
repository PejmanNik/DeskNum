import CoreGraphics
import Foundation

/// The Dock switches Spaces on a horizontal swipe. macOS 27 accepts a synthetic
/// swipe only with a serialized IOHID payload in CGEvent field 4205 (0x106D).
enum DockSwipe {
    enum Phase: Int64, CaseIterable { case began = 1, changed = 2, ended = 4 }

    /// Posts all swipes, or none: a truncated sequence leaves the Dock mid-swipe.
    static func post(steps: Int, sign: Double) -> Bool {
        var events: [CGEvent] = []
        for _ in 0..<steps {
            for phase in Phase.allCases {
                guard let event = event(phase, sign: sign) else { return false }
                events.append(event)
            }
        }
        events.forEach { $0.post(tap: .cgSessionEventTap) }
        return true
    }

    static func event(_ phase: Phase, sign: Double) -> CGEvent? {
        guard let event = CGEvent(source: nil) else { return nil }
        func set(_ field: UInt32, _ value: Int64) { event.setIntegerValueField(CGEventField(rawValue: field)!, value: value) }
        func set(_ field: UInt32, _ value: Double) { event.setDoubleValueField(CGEventField(rawValue: field)!, value: value) }
        set(55, Int64(30))        // event type: Dock control
        set(110, Int64(23))       // HID type: Dock swipe
        set(132, phase.rawValue)
        set(124, sign * 0.1)      // progress
        set(123, Int64(1))        // horizontal
        set(125, 0.1)             // position x
        if phase == .ended { set(129, sign * 9999) }  // velocity x

        let time = event.timestamp != 0 ? event.timestamp : mach_absolute_time()
        let payload = payload(phase, sign: sign, timestamp: time)
        // Appending a field is only valid for serialization version 2.
        guard var data = event.data as Data?, data.starts(with: [0, 0, 0, 2]) else { return nil }
        data += [UInt8(payload.count >> 8), UInt8(payload.count & 0xFF), 0x10, 0x6D] + payload
        return CGEvent(withDataAllocator: nil, data: data as CFData)
    }

    static func payload(_ phase: Phase, sign: Double, timestamp: UInt64) -> [UInt8] {
        var bytes: [UInt8] = []
        func add<T: FixedWidthInteger>(_ values: T...) {
            for value in values { withUnsafeBytes(of: value.littleEndian) { bytes += $0 } }
        }
        func fixed(_ value: Double) -> Int32 { Int32(value * 65536) }
        let ended = phase == .ended
        add(timestamp, 0)                                       // time, sender
        add(UInt32(0), 0, ended ? 2 : 1)                        // options, attribute length, event count
        add(UInt32(40), 23, UInt32(phase.rawValue) << 24, 0)    // swipe record: size, type, phase, depth
        add(fixed(0.1), 0, 0)                                   // position
        add(UInt32(0))                                          // mask
        add(UInt16(1), 3)                                       // horizontal, flavor
        add(fixed(sign * 0.1))                                  // progress
        if ended {
            add(UInt32(28), 9, 0, 1)                            // velocity record: size, type, options, depth
            add(fixed(sign * 9999), 0, 0)
        }
        return bytes
    }
}
