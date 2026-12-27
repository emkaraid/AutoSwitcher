import Carbon

/// Main run loop only. Background detection receives immutable snapshots.
struct WordBuffer {
    private(set) var text = ""
    private(set) var overflow = false
    mutating func clear() { self = WordBuffer() }
    mutating func append(_ value:String) {
        guard !overflow else { return }
        text.append(value)
        if text.count > 32 { text = ""; overflow = true }
    }
    mutating func dropLast() { if !text.isEmpty { text.removeLast() } }
    mutating func set(_ value:String) { clear(); append(value) }
}

struct PendingKeys {
    typealias Key = (code: CGKeyCode, flags: CGEventFlags)
    private(set) var items: [Key] = []
    mutating func enqueue(_ code:CGKeyCode, _ flags:CGEventFlags) -> Bool {
        guard items.count < 64 else { return false }
        items.append((code,flags))
        return true
    }
    mutating func clear() { items.removeAll(keepingCapacity:true) }
    mutating func drain(for target:KeyboardLayout, using layoutManager:LayoutManager) -> [AutoCorrector.ReplayItem] {
        defer { clear() }
        return items.map { key in
            let flags = key.flags
            if flags.intersection([.maskCommand,.maskControl,.maskAlternate]).isEmpty,
               LayoutManager.isTextKey(key.code),
               let text = layoutManager.character(forKeyCode:key.code,shift:flags.contains(.maskShift),
                                                   capsLock:flags.contains(.maskAlphaShift),in:target),
               !text.isEmpty { return .text(text) }
            return .key(key.code, flags)
        }
    }
}
