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
        guard AXValueGetValue(raw as! AXValue,.cfRange,&range), range.location >= 0 else { return nil }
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
    enum Replacement { case done, fallback, abort }
    func replaceSuffix(_ old: String, with new: String) -> Replacement {
        guard let field, let caret = selectedRange else { return .fallback }
        guard caret.length == 0, caret.location >= old.utf16.count else { return .abort }
        let range = CFRange(location: caret.location-old.utf16.count, length: old.utf16.count)
        guard let actual = text(range) else { return .fallback }
        guard actual.caseInsensitiveCompare(old) == .orderedSame else { return .abort }
        guard canSet(kAXSelectedTextRangeAttribute), canSet(kAXSelectedTextAttribute) else { return .fallback }
        guard valid(), select(range) else { return .abort }
        guard valid(), selectedRange?.location == range.location, selectedRange?.length == range.length,
              text(range) == actual else {
            if valid() { _ = select(caret) }
            return .abort
        }
        let status = AXUIElementSetAttributeValue(field,kAXSelectedTextAttribute as CFString,new as CFString)
        if status == .success { return .done }
        if valid() { _ = select(caret) }
        return .abort
    }
}
