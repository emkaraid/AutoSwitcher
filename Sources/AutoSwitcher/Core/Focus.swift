import AppKit
import Carbon
import ApplicationServices

struct Focus {
    let pid: pid_t
    let field: AXUIElement?
    let epoch: Int
    static var generation = 0 // main thread
    static func invalidate() { generation &+= 1 }
    static func attribute(_ element: AXUIElement, _ key: String) -> CFTypeRef? {
        var result: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element,key as CFString,&result) == .success else { return nil }
        return result
    }
    static func focused(_ pid: pid_t) -> AXUIElement? {
        let app = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(app, 0.045)
        guard let value = attribute(app,kAXFocusedUIElementAttribute),
              CFGetTypeID(value) == AXUIElementGetTypeID() else { return nil }
        let item = value as! AXUIElement
        AXUIElementSetMessagingTimeout(item, 0.045)
        return item
    }
    static func capture() -> Focus? {
        guard !IsSecureEventInputEnabled(), !AppIgnoreList.isFrontmostAppIgnored(),
              let pid = NSWorkspace.shared.frontmostApplication?.processIdentifier else { return nil }
        let item = focused(pid)
        if let item, attribute(item,kAXSubroleAttribute) as? String == kAXSecureTextFieldSubrole { return nil }
        return Focus(pid:pid, field:item, epoch:generation)
    }
    func valid(checkField: Bool = true) -> Bool {
        guard epoch == Self.generation, !IsSecureEventInputEnabled(), !AppIgnoreList.isFrontmostAppIgnored(),
              NSWorkspace.shared.frontmostApplication?.processIdentifier == pid else { return false }
        if checkField, let field {
            guard let current = Self.focused(pid), CFEqual(current,field),
                  Self.attribute(current,kAXSubroleAttribute) as? String != kAXSecureTextFieldSubrole else { return false }
        }
        return true
    }
    var selectedRange: CFRange? {
        guard let field, let raw = Self.attribute(field,kAXSelectedTextRangeAttribute),
              CFGetTypeID(raw) == AXValueGetTypeID() else { return nil }
        var range = CFRange()
        guard AXValueGetValue(raw as! AXValue,.cfRange,&range), range.location >= 0, range.length >= 0 else { return nil }
        return range
    }
    func text(_ range: CFRange) -> String? {
        var copy = range
        var output: CFTypeRef?
        guard let field, let param = AXValueCreate(.cfRange,&copy),
              AXUIElementCopyParameterizedAttributeValue(field,kAXStringForRangeParameterizedAttribute as CFString,param,&output) == .success else { return nil }
        return output as? String
    }
    func canSet(_ name: String) -> Bool {
        var ok: DarwinBoolean = false
        guard let field else { return false }
        return AXUIElementIsAttributeSettable(field,name as CFString,&ok) == .success && ok.boolValue
    }
    func select(_ range: CFRange) -> Bool {
        var copy = range
        guard let field, let val = AXValueCreate(.cfRange,&copy) else { return false }
        return AXUIElementSetAttributeValue(field,kAXSelectedTextRangeAttribute as CFString,val) == .success
    }
    // Chromium reports successful AX selection before it takes effect, and
    // can acknowledge AXSelectedText without editing a contenteditable field.
    // Avoid changing the selection there. Verify the suffix before using keys.
    var isWebEditor: Bool {
        guard var node = field else { return false }
        let id = NSRunningApplication(processIdentifier:pid)?.bundleIdentifier ?? ""
        if ["com.openai.codex","com.google.Chrome","com.brave.Browser",
            "com.microsoft.edgemac","org.chromium.Chromium"].contains(id) { return true }
        for _ in 0..<8 {
            if Self.attribute(node,kAXRoleAttribute) as? String == "AXWebArea" { return true }
            guard let parent = Self.attribute(node,kAXParentAttribute),
                  CFGetTypeID(parent) == AXUIElementGetTypeID() else { break }
            node = parent as! AXUIElement
        }
        return false
    }

    static func matches(_ actual: String, _ expected: String) -> Bool {
        // contenteditable represents trailing spaces as NBSP.
        func normalized(_ s: String) -> String {
            s.replacingOccurrences(of:"\u{00a0}",with:" ")
        }
        return normalized(actual) == normalized(expected)
    }

    // Word capitalizes the first letter of a paragraph after Space. Only
    // allow that single change during an explicit undo at paragraph start.
    static func wordCapitalization(_ actual:String, _ expected:String) -> Bool {
        guard let first = expected.first, first.isLowercase,
              expected.dropFirst().contains(where: \.isLetter),
              expected.last?.isWhitespace == true else { return false }
        let capitalized = first.uppercased() + expected.dropFirst()
        return capitalized.utf16.count == expected.utf16.count && matches(actual,capitalized)
    }

    private func wordAtParagraphStart(_ range:CFRange) -> Bool {
        guard NSRunningApplication(processIdentifier:pid)?.bundleIdentifier == "com.microsoft.Word" else { return false }
        if range.location == 0 { return true }
        guard let previous = text(CFRange(location:range.location-1,length:1)) else { return false }
        return previous == "\n" || previous == "\r"
    }

    // These rules apply to edits of an entire word, never to an explicit selection.
    static func startsWord(after previous: Character) -> Bool {
        previous.isWhitespace || "([{«‹“„‘\"!?…—–".contains(previous)
    }

    static func endsWord(before next: Character) -> Bool {
        next.isWhitespace || ")]}»›”’\"!?…—–".contains(next)
    }

    /// The word can grow after an early correction. Its start and the text
    /// on either side must stay the same. Keep only process-local hashes.
    struct Anchor: Equatable {
        let start: Int
        private let left: Int
        private let right: Int

        init(start: Int, left: String, right: String) {
            self.start = start
            self.left = left.replacingOccurrences(of:"\u{a0}", with:" ").hashValue
            self.right = right.replacingOccurrences(of:"\u{a0}", with:" ").hashValue
        }
    }

    private var characterCount: Int? {
        guard let field, let n = Self.attribute(field,kAXNumberOfCharactersAttribute) as? NSNumber,
              n.intValue >= 0 else { return nil }
        return n.intValue
    }

    /// Rejoin only after crossing a deletion boundary in this same field.
    /// No whole-field value, arbitrary identifier, or truncated word is used.
    func rejoinedWord(endingIn suffix: String) -> String? {
        guard !suffix.isEmpty, valid(), let caret = selectedRange, caret.length == 0,
              caret.location > suffix.utf16.count else { return nil }
        let count = min(WordBuffer.limit + 1, caret.location)
        let range = CFRange(location:caret.location-count,length:count)
        guard let before = text(range), before.utf16.count == count,
              let joined = Self.joined(before:before, atStart:range.location == 0, suffix:suffix),
              valid(), let current = selectedRange, current.location == caret.location,
              current.length == 0 else { return nil }
        return joined
    }

    static func joined(before: String, atStart: Bool, suffix: String) -> String? {
        let part = before.reversed().prefix { !startsWord(after:$0) }
        guard !suffix.isEmpty, part.count > suffix.count, part.count <= WordBuffer.limit,
              part.count < before.count || atStart else { return nil }
        let whole = String(part.reversed())
        guard whole.hasSuffix(suffix), whole.allSatisfy(\.isLetter) else { return nil }
        return whole
    }

    enum Replacement { case done, verifiedKeys, abort }
    func replaceSuffix(_ old: String, with new: String, expected: Anchor?,
                       explicitUndo: Bool = false, prepare: (Anchor) -> Bool) -> Replacement {
        guard !old.isEmpty, valid(), let field, let caret = selectedRange,
              caret.length == 0, caret.location >= old.utf16.count,
              let count = characterCount, count >= caret.location else { return .abort }
        let range = CFRange(location:caret.location-old.utf16.count, length:old.utf16.count)
        // AX offsets are UTF-16. Never treat a failed read as end-of-field.
        // One small read covers the candidate and up to eight units per side.
        let leftLength = min(8,range.location)
        let rightLength = min(8,count-caret.location)
        let context = CFRange(location:range.location-leftLength,
                              length:leftLength+range.length+rightLength)
        guard let fragment = text(context), fragment.utf16.count == context.length else { return .abort }
        let units = fragment.utf16
        let left = String(decoding:units.prefix(leftLength),as:UTF16.self)
        let right = String(decoding:units.suffix(rightLength),as:UTF16.self)
        if let previous = left.last, !Self.startsWord(after:previous) {
            Diag.log("correction skipped: not at word start")
            return .abort
        }
        if let next = right.first, !Self.endsWord(before:next) {
            Diag.log("correction skipped: not at word end")
            return .abort
        }
        let anchor = Anchor(start:range.location,left:left,right:right)
        if let expected, anchor != expected {
            Diag.log("correction skipped: position or context changed")
            return .abort
        }
        let actual = String(decoding:units.dropFirst(leftLength).prefix(range.length),as:UTF16.self)
        guard Self.matches(actual,old) || (explicitUndo && Self.wordCapitalization(actual,old) && wordAtParagraphStart(range)) else {
            Diag.log("correction skipped: suffix mismatch")
            return .abort
        }
        func unchanged() -> Bool { characterCount == count && text(context) == fragment }
        guard prepare(anchor), valid() else { return .abort }
        let useKeys = isWebEditor || !canSet(kAXSelectedTextRangeAttribute) || !canSet(kAXSelectedTextAttribute)
        guard valid(), let current = selectedRange, current.location == caret.location,
              current.length == 0, unchanged() else { return .abort }
        if useKeys { return .verifiedKeys }
        guard select(range) else { return .abort }
        guard valid(), selectedRange?.location == range.location, selectedRange?.length == range.length,
              unchanged() else {
            if valid() { _ = select(caret) }
            return .abort
        }
        let status = AXUIElementSetAttributeValue(field,kAXSelectedTextAttribute as CFString,new as CFString)
        if status == .success { return .done }
        if valid() { _ = select(caret) }
        return .abort
    }
}
