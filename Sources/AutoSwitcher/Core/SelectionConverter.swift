//
//  SelectionConverter.swift
//  AutoSwitcher
//
//  ⌥⇧R: convert the currently selected text to the other layout.
//  Works through the pasteboard: synthesize ⌘C, read the selection,
//  convert by dominant script, paste the result with ⌘V, then restore
//  the user's previous clipboard — every item and every type (text, rich
//  text, images, file references), not just the plain-text flavour.
//

import AppKit
import CoreGraphics
import Carbon.HIToolbox

enum SelectionConverter {

    /// One conversion at a time: a second ⌥⇧R while the first is still
    /// juggling the clipboard would snapshot OUR temporary content and
    /// "restore" that, losing the user's real clipboard.
    private static var busy = false

    /// Pure conversion logic (unit-tested): decide the dominant script of
    /// the text and convert it to the opposite layout. Returns nil when the
    /// text contains no EN/RU letters at all.
    static func convertDominant(_ text: String) -> (converted: String, target: KeyboardLayout)? {
        var latin = 0
        var cyrillic = 0
        for s in text.unicodeScalars {
            if (0x41...0x5A).contains(s.value) || (0x61...0x7A).contains(s.value) {
                latin += 1
            } else if (0x0400...0x04FF).contains(s.value) {
                cyrillic += 1
            }
        }
        if latin == 0 && cyrillic == 0 { return nil }
        let from: KeyboardLayout = latin >= cyrillic ? .english : .russian
        let to: KeyboardLayout = (from == .english) ? .russian : .english
        return (LayoutDetector.convert(text, from: from, to: to), to)
    }

    static func changeRegister(_ value: String) -> String {
        value == value.uppercased() ? value.lowercased() : value.uppercased()
    }

    static func convertSelection(layoutManager: LayoutManager, changeCase: Bool = false) {
        guard !busy, let focus = Focus.capture() else { return }
        busy = true
        func convert(_ string: String) -> (String, KeyboardLayout?)? {
            if changeCase { return (changeRegister(string),nil) }
            guard let r = convertDominant(string), layoutManager.available(r.target) else { return nil }
            return (r.converted,r.target)
        }
        let range = focus.selectedRange
        if let range, range.length == 0 { busy = false; return }
        if !focus.isWebEditor, let range, let field = focus.field, let original = focus.text(range), focus.canSet(kAXSelectedTextAttribute) {
            defer { busy = false }
            guard let (replacement,target) = convert(original), focus.valid(),
                  focus.selectedRange?.location == range.location, focus.selectedRange?.length == range.length,
                  AXUIElementSetAttributeValue(field,kAXSelectedTextAttribute as CFString,replacement as CFString) == .success else { return }
            if let target { layoutManager.switchTo(target) }
            return
        }
        // Clipboard fallback for controls without AXSelectedText. Work only on main.
        let pb = NSPasteboard.general
        func whenReleased(_ remaining: Int = 50, _ body: @escaping () -> Void) {
            guard remaining > 0, focus.valid() else { busy = false; return }
            if CGEventSource.flagsState(.combinedSessionState).intersection([.maskAlternate,.maskShift,.maskControl,.maskCommand]).isEmpty {
                body()
            } else {
                DispatchQueue.main.asyncAfter(deadline:.now()+0.02) { whenReleased(remaining-1, body) }
            }
        }
        // Chromium may return success for an AX write without editing.
        // Paste over the verified selection, without sending Cmd-C.
        if let range, let original = focus.text(range) {
            guard let (replacement,target) = convert(original) else { busy=false; return }
            whenReleased {
                let count = pb.changeCount
                let saved = snapshot(pb)
                guard pb.changeCount == count, focus.valid(),
                      let selected = focus.selectedRange, selected.location == range.location,
                      selected.length == range.length, focus.text(range) == original,
                      pb.changeCount == count else { busy=false; return }
                pb.clearContents()
                guard pb.setString(replacement,forType:.string) else {
                    restore(pb,saved); busy=false; return
                }
                let ours = pb.changeCount
                postShortcut(virtualKey:CGKeyCode(kVK_ANSI_V))
                DispatchQueue.main.asyncAfter(deadline:.now()+0.4) {
                    if pb.changeCount == ours { restore(pb,saved) }
                    defer { busy=false }
                    let edited = CFRange(location:range.location,length:replacement.utf16.count)
                    if let target, focus.valid(), let actual = focus.text(edited),
                       Focus.matches(actual,replacement) {
                        layoutManager.switchTo(target)
                    }
                }
            }
            return
        }
        whenReleased {
            let count = pb.changeCount
            let saved = snapshot(pb)
            guard count == pb.changeCount, focus.valid() else { busy = false; return }
            postShortcut(virtualKey: CGKeyCode(kVK_ANSI_C))
            func waitForCopy(_ attempts: Int) {
                guard focus.valid() else { busy = false; return }
                if pb.changeCount == count && attempts > 0 {
                    DispatchQueue.main.asyncAfter(deadline:.now()+0.04) { waitForCopy(attempts-1) }
                    return
                }
                let copied = pb.changeCount
                guard copied != count, let selection=pb.string(forType:.string), !selection.isEmpty,
                      let (out,target) = convert(selection), focus.valid(), pb.changeCount == copied else {
                    if copied != count && pb.changeCount == copied { restore(pb,saved) }
                    busy=false
                    return
                }
                whenReleased {
                    guard pb.changeCount == copied, focus.valid() else { busy=false; return }
                    pb.clearContents()
                    guard pb.setString(out,forType:.string) else { restore(pb,saved); busy=false; return }
                    let ours = pb.changeCount
                    postShortcut(virtualKey: CGKeyCode(kVK_ANSI_V))
                    DispatchQueue.main.asyncAfter(deadline:.now()+0.4) {
                        if pb.changeCount == ours { restore(pb,saved) }
                        if let target, focus.valid() { layoutManager.switchTo(target) }
                        busy=false
                    }
                }
            }
            waitForCopy(15)
        }
    }

    /// Deep copy of everything on the pasteboard, item by item and type by
    /// type, so it can be put back exactly as it was.
    private static func snapshot(_ pb: NSPasteboard) -> [NSPasteboardItem] {
        (pb.pasteboardItems ?? []).map { item in
            let copy = NSPasteboardItem()
            for type in item.types {
                if let data = item.data(forType: type) {
                    copy.setData(data, forType: type)
                }
            }
            return copy
        }
    }

    private static func restore(_ pb: NSPasteboard, _ saved: [NSPasteboardItem]) {
        pb.clearContents()
        if !saved.isEmpty {
            pb.writeObjects(saved)
        }
    }

    private static func postShortcut(virtualKey: CGKeyCode) {
        guard let source = CGEventSource(stateID: .combinedSessionState) else { return }
        if let down = CGEvent(keyboardEventSource: source, virtualKey: virtualKey, keyDown: true) {
            down.flags = .maskCommand
            down.setIntegerValueField(.eventSourceUserData, value: AutoCorrector.syntheticEventUserData)
            down.post(tap: .cghidEventTap)
        }
        if let up = CGEvent(keyboardEventSource: source, virtualKey: virtualKey, keyDown: false) {
            up.flags = .maskCommand
            up.setIntegerValueField(.eventSourceUserData, value: AutoCorrector.syntheticEventUserData)
            up.post(tap: .cghidEventTap)
        }

    }
}
