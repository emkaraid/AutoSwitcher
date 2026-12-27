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

    // A click, caret movement, focus change or paste can leave the buffer
    // holding only the end of a word. Read one extra UTF-16 unit with the
    // candidate. A matching suffix alone does not establish a word boundary.
    static func startsWord(after previous: Character) -> Bool {
        previous.isWhitespace || "([{«‹“„‘\"!?…—–".contains(previous)
    }

    enum Replacement { case done, verifiedKeys, abort }
    func replaceSuffix(_ old: String, with new: String, requireWordStart: Bool,
                       explicitUndo: Bool = false, prepare: () -> Bool) -> Replacement {
        guard !old.isEmpty, valid(), let field, let caret = selectedRange else { return .abort }
        guard caret.length == 0, caret.location >= old.utf16.count else { return .abort }
        let range = CFRange(location: caret.location-old.utf16.count, length: old.utf16.count)
        let checkLeft = requireWordStart && range.location > 0
        let context = checkLeft ? CFRange(location:range.location-1, length:range.length+1) : range
        guard let fragment = text(context), fragment.utf16.count == context.length else { return .abort }
        let actual: String
        if checkLeft {
            guard let previous = fragment.first, previous.utf16.count == 1,
                  Self.startsWord(after:previous) else {
                Diag.log("correction skipped: not at word start")
                return .abort
            }
            actual = String(fragment.dropFirst())
        } else {
            actual = fragment
        }
        guard Self.matches(actual,old) || (explicitUndo && Self.wordCapitalization(actual,old) && wordAtParagraphStart(range)) else {
            Diag.log("correction skipped: suffix mismatch, same length=\(actual.utf16.count == old.utf16.count)")
            return .abort
        }
        // Switch only after validating the fragment. Recheck the same context
        // after the switch, including the separator, but never select it.
        guard prepare(), valid() else { return .abort }
        let useKeys = isWebEditor || !canSet(kAXSelectedTextRangeAttribute) || !canSet(kAXSelectedTextAttribute)
        guard valid(), let current = selectedRange, current.location == caret.location,
              current.length == 0, text(context) == fragment else { return .abort }
        if useKeys { return .verifiedKeys }
        guard select(range) else { return .abort }
        guard valid(), selectedRange?.location == range.location, selectedRange?.length == range.length,
              text(context) == fragment else {
            if valid() { _ = select(caret) }
            return .abort
        }
        let status = AXUIElementSetAttributeValue(field,kAXSelectedTextAttribute as CFString,new as CFString)
        if status == .success { return .done }
        if valid() { _ = select(caret) }
        return .abort
    }
}
