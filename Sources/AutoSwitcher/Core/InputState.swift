import Carbon

/// Main run loop only. Background detection receives immutable snapshots.
struct WordBuffer {
    static let limit = 32
    private(set) var text = ""
    // Count characters rather than retaining long inputs. Backspace must
    // be able to empty an overflowed buffer without a delimiter.
    private(set) var discarded = 0
    var overflow: Bool { discarded > 0 }
    mutating func clear() { self = WordBuffer() }
    mutating func append(_ value:String) {
        if overflow { discarded += value.count; return }
        text.append(value)
        if text.count > Self.limit { discarded = text.count; text = "" }
    }
    mutating func dropLast() {
        if overflow { discarded -= 1 }
        else if !text.isEmpty { text.removeLast() }
    }
    mutating func set(_ value:String) { clear(); append(value) }
}

/// Holds at most one typed prefix from this edit session. Never keep
/// contents read from other fields or long inputs here.
struct PreviousWord {
    private(set) var word: String
    private(set) var gap: Int

    init?(_ word: String, boundary: String) {
        guard !word.isEmpty, word.count <= WordBuffer.limit,
              word.allSatisfy(\.isLetter), !boundary.isEmpty,
              boundary.allSatisfy(\.isWhitespace) else { return nil }
        self.word = word
        gap = boundary.count
    }

    mutating func backspace() {
        if gap > 0 { gap -= 1 }
        else if !word.isEmpty { word.removeLast() }
    }

    func matches(_ candidate: String, suffix: String) -> Bool {
        gap == 0 && !word.isEmpty && candidate == word + suffix
    }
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
