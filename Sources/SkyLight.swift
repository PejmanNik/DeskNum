import ApplicationServices
import Foundation
import MachO

/// Private functions, loaded by name. A missing optional one disables only the
/// feature that needs it.
enum SkyLight {
    typealias NotifyProc = @convention(c) (UInt32, UnsafeMutableRawPointer?, Int, UnsafeMutableRawPointer?, Int32) -> Void

    private static let handle = dlopen("/System/Library/PrivateFrameworks/SkyLight.framework/SkyLight", RTLD_LAZY)
    private static let anyImage = UnsafeMutableRawPointer(bitPattern: -2)  // RTLD_DEFAULT

    private static func load<T>(_ name: String, _ type: T.Type, from image: UnsafeMutableRawPointer? = handle) -> T? {
        guard let image, let symbol = dlsym(image, name) else { return nil }
        return unsafeBitCast(symbol, to: type)
    }

    static let connection = load("SLSMainConnectionID", (@convention(c) () -> Int32).self)?() ?? 0
    private static let copyManagedDisplaySpaces =
        load("SLSCopyManagedDisplaySpaces", (@convention(c) (Int32) -> Unmanaged<CFArray>?).self)
    private static let copyActiveMenuBarDisplay =
        load("SLSCopyActiveMenuBarDisplayIdentifier", (@convention(c) (Int32) -> Unmanaged<CFString>?).self)
    private static let copySpacesForWindows =
        load("SLSCopySpacesForWindows", (@convention(c) (Int32, Int32, CFArray) -> Unmanaged<CFArray>?).self)
    private static let displayIsAnimating =
        load("SLSManagedDisplayIsAnimating", (@convention(c) (Int32, CFString) -> Bool).self)
    private static let registerNotify =
        load("SLSRegisterConnectionNotifyProc", (@convention(c) (Int32, NotifyProc, UInt32, UnsafeMutableRawPointer?) -> CGError).self)
    private static let setFrontProcess =
        load("_SLPSSetFrontProcessWithOptions", (@convention(c) (UnsafeMutablePointer<ProcessSerialNumber>, UInt32, UInt32) -> CGError).self)
    private static let processForPID =
        load("GetProcessForPID", (@convention(c) (pid_t, UnsafeMutablePointer<ProcessSerialNumber>) -> OSStatus).self, from: anyImage)
    private static let axGetWindow =
        load("_AXUIElementGetWindow", (@convention(c) (AXUIElement, UnsafeMutablePointer<CGWindowID>) -> AXError).self, from: anyImage)

    static var isUsable: Bool { connection != 0 && copyManagedDisplaySpaces != nil }

    static func managedDisplaySpaces() -> [[String: Any]] {
        copyManagedDisplaySpaces?(connection)?.takeRetainedValue() as? [[String: Any]] ?? []
    }

    static func activeMenuBarDisplay() -> String? {
        copyActiveMenuBarDisplay?(connection)?.takeRetainedValue() as String?
    }

    static func spaces(ofWindow window: CGWindowID) -> [UInt64] {
        let list = [NSNumber(value: window)] as CFArray
        let spaces = copySpacesForWindows?(connection, 7, list)?.takeRetainedValue() as? [NSNumber]
        return spaces?.map(\.uint64Value) ?? []
    }

    static func isAnimating(display: String) -> Bool {
        displayIsAnimating?(connection, display as CFString) ?? false
    }

    /// Calls `proc` when a Space is created (1327) or destroyed (1328).
    static func observeSpaceList(_ proc: NotifyProc) {
        for event: UInt32 in [1327, 1328] { _ = registerNotify?(connection, proc, event, nil) }
    }

    /// Brings one exact window to the front. A plain activation lets macOS pick one.
    static func setFront(pid: pid_t, window: CGWindowID) -> Bool {
        var psn = ProcessSerialNumber()
        guard let setFrontProcess, let processForPID, processForPID(pid, &psn) == noErr else { return false }
        return setFrontProcess(&psn, window, 0x200) == .success  // 0x200: user generated
    }

    static func windowID(_ window: AXUIElement) -> CGWindowID {
        var id: CGWindowID = 0
        _ = axGetWindow?(window, &id)
        return id
    }

    // MARK: Window move

    private typealias AllocFn = @convention(c) (AnyClass, Selector) -> Unmanaged<AnyObject>?
    private typealias InitFn = @convention(c) (Unmanaged<AnyObject>, Selector, NSArray, UInt64) -> Unmanaged<AnyObject>?

    private static let performBridgedOperation: (@convention(c) (AnyObject) -> Void)? =
        findLocalSymbol(prefix: "__ZL54SLSPerformAsynchronousBridgedWindowManagementOperationP")
            .map { unsafeBitCast($0, to: (@convention(c) (AnyObject) -> Void).self) }

    /// Queues a move of `window` to `space`. Returns false when the API is missing.
    static func move(window: CGWindowID, to space: UInt64) -> Bool {
        let alloc = NSSelectorFromString("alloc"), initialize = NSSelectorFromString("initWithWindows:spaceID:")
        guard let perform = performBridgedOperation,
              let cls = NSClassFromString("SLSBridgedMoveWindowsToManagedSpaceOperation"),
              let meta = object_getClass(cls), class_getInstanceMethod(cls, initialize) != nil,
              let allocIMP = class_getMethodImplementation(meta, alloc),
              let initIMP = class_getMethodImplementation(cls, initialize),
              // alloc returns +1. init consumes it and returns +1.
              let raw = unsafeBitCast(allocIMP, to: AllocFn.self)(cls, alloc),
              let operation = unsafeBitCast(initIMP, to: InitFn.self)(raw, initialize, [NSNumber(value: window)], space)
        else { return false }
        perform(operation.takeRetainedValue())
        return true
    }

    /// Finds a file-local SkyLight function, which dlsym cannot see. Its mangled
    /// parameter type varies between releases, so this matches by prefix.
    private static func findLocalSymbol(prefix: String) -> UnsafeMutableRawPointer? {
        _ = handle
        guard let index = (0..<_dyld_image_count()).first(where: {
            _dyld_get_image_name($0).map { strstr($0, "/SkyLight.framework/") != nil } ?? false
        }), let header = _dyld_get_image_header(index) else { return nil }
        let slide = _dyld_get_image_vmaddr_slide(index)

        var linkedit: segment_command_64?, symtab: symtab_command?
        var cursor = UnsafeRawPointer(header) + MemoryLayout<mach_header_64>.size
        for _ in 0..<header.pointee.ncmds {
            let command = cursor.load(as: load_command.self)
            if command.cmd == UInt32(LC_SYMTAB) { symtab = cursor.load(as: symtab_command.self) }
            if command.cmd == UInt32(LC_SEGMENT_64) {
                let segment = cursor.load(as: segment_command_64.self)
                let isLinkedit = withUnsafeBytes(of: segment.segname) { strncmp($0.baseAddress!, "__LINKEDIT", 16) == 0 }
                if isLinkedit { linkedit = segment }
            }
            cursor += Int(command.cmdsize)
        }
        guard let linkedit, let symtab,
              let base = UnsafeRawPointer(bitPattern: Int(linkedit.vmaddr) + slide - Int(linkedit.fileoff)) else { return nil }
        let symbols = (base + Int(symtab.symoff)).assumingMemoryBound(to: nlist_64.self)
        let strings = (base + Int(symtab.stroff)).assumingMemoryBound(to: CChar.self)
        let length = strlen(prefix)
        for i in 0..<Int(symtab.nsyms) {
            let symbol = symbols[i]
            guard symbol.n_type & UInt8(N_STAB) == 0, symbol.n_type & UInt8(N_TYPE) == UInt8(N_SECT), symbol.n_value != 0,
                  strncmp(strings + Int(symbol.n_un.n_strx), prefix, length) == 0 else { continue }
            return UnsafeMutableRawPointer(bitPattern: Int(symbol.n_value) + slide)
        }
        return nil
    }
}
