import AppKit
import Carbon

// MARK: - Keyboard model (US/ABC keycaps)

/// Physical key + Shift for every character on the ABC layout, computed
/// from the layout itself so it matches the real keyboard.
let keyFor: [Character: (CGKeyCode, Bool)] = {
    var map: [Character: (CGKeyCode, Bool)] = [:]
    let filter = [kTISPropertyInputSourceID!: "com.apple.keylayout.ABC" as CFString] as CFDictionary
    guard let src = (TISCreateInputSourceList(filter, true)?.takeRetainedValue() as? [TISInputSource])?.first,
          let raw = TISGetInputSourceProperty(src, kTISPropertyUnicodeKeyLayoutData) else { return map }
    let data = Unmanaged<CFData>.fromOpaque(raw).takeUnretainedValue()
    let layout = UnsafeRawPointer(CFDataGetBytePtr(data)!).assumingMemoryBound(to: UCKeyboardLayout.self)
    for code in 0..<0x33 {   // all ANSI text keys live below kVK_Delete
        for shift in [false, true] {
            var dead: UInt32 = 0, len = 0
            var chars = [UniChar](repeating: 0, count: 4)
            let mods: UInt32 = shift ? UInt32((shiftKey >> 8) & 0xFF) : 0
            UCKeyTranslate(layout, UInt16(code), UInt16(kUCKeyActionDown), mods, UInt32(LMGetKbdType()),
                           OptionBits(kUCKeyTranslateNoDeadKeysBit), &dead, 4, &len, &chars)
            if len == 1, let ch = String(utf16CodeUnits: chars, count: 1).first, map[ch] == nil {
                map[ch] = (CGKeyCode(code), shift)
            }
        }
    }
    map[" "] = (CGKeyCode(kVK_Space), false)
    return map
}()

/// TIS is main-thread-only (macOS 27 asserts it), and the test steps run on
/// a background thread — so hop to main for every TIS call.
func onMain<T>(_ work: () -> T) -> T {
    Thread.isMainThread ? work() : DispatchQueue.main.sync(execute: work)
}

func selectLayout(_ id: String) {
    onMain {
        let filter = [kTISPropertyInputSourceID!: id as CFString] as CFDictionary
        if let src = (TISCreateInputSourceList(filter, false)?.takeRetainedValue() as? [TISInputSource])?.first {
            TISSelectInputSource(src)
        }
    }
}

func currentLayoutID() -> String {
    onMain {
        let s = TISCopyCurrentKeyboardInputSource().takeRetainedValue()
        return Unmanaged<CFString>.fromOpaque(TISGetInputSourceProperty(s, kTISPropertyInputSourceID)).takeUnretainedValue() as String
    }
}
