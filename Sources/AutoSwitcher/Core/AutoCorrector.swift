import Foundation
import CoreGraphics
import AppKit
import Carbon.HIToolbox

extension Notification.Name {
    /// Posted (on main) after a correction finishes — drives the brief
    /// arrows animation of the menu-bar icon.
    static let autoSwitcherDidCorrect = Notification.Name("AutoSwitcherDidCorrect")
}

final class AutoCorrector {

    // While a correction is in flight we set this flag so the KeyboardMonitor
    // ignores its own synthesized keystrokes (we also tag them with a sentinel
    // user data on the events themselves as a belt-and-braces measure).
    // Written on the correction queue, read on the tap thread — always
    // accessed under `lock`.
    private var _isCorrecting = false
    private let lock = NSLock()

    var isCorrecting: Bool {
        lock.lock(); defer { lock.unlock() }
        return _isCorrecting
    }

    /// Sentinel user-data value used to mark events we post ourselves so we
    /// can ignore them when they come back through the system tap.
    static let syntheticEventUserData: Int64 = 0xA17C0_DE

    /// Marks the user's own keystrokes that we re-post after a correction.
    /// Unlike synthetic events the monitor DOES track these (buffer, last
    /// word) — they are real typing, just delivered a few ms late.
    static let replayEventUserData: Int64 = 0xA17C0_DF

    /// A keystroke swallowed during a correction, ready to be replayed.
    enum ReplayItem {
        case text(String)                  // a text key, already rendered for the target layout
        case key(CGKeyCode, CGEventFlags)  // shortcuts, Delete, arrows… — re-pressed by key code
    }

    /// Installed by KeyboardMonitor. Called on the main thread; returns —
    /// and clears — the keystrokes swallowed so far, rendered for `target`.
    var takeQueuedKeys: ((KeyboardLayout) -> [ReplayItem])?

    private let layoutManager: LayoutManager

    /// Records the last correction so SmartUndoManager can revert it.
    struct LastCorrection {
        let originalWrongText: String   // the word the user actually typed
        var originalTrailing: String    // the boundary they typed after it, as typed
        var correctedText: String       // what we typed instead (word + converted boundary)
        let fromLayout: KeyboardLayout  // layout active when user was typing
        let toLayout: KeyboardLayout    // layout we switched to
        let timestamp: Date
        /// True for user-initiated ⌥ conversions. Those must NOT go through
        /// the auto-revert paths (Backspace / ⌥ revert): toggling back is
        /// handled by converting again, and feeding manual toggles into the
        /// "add to Dictionary" flow would pollute the whitelist.
        let isManual: Bool
    }
    // Same cross-thread story as isCorrecting: written on the correction
    // queue, read on the tap thread when Backspace arrives.
    private var _lastCorrection: LastCorrection?

    var lastCorrection: LastCorrection? {
        lock.lock(); defer { lock.unlock() }
        return _lastCorrection
    }

    init(layoutManager: LayoutManager) {
        self.layoutManager = layoutManager
    }

    private var lastFocus: Focus?
    func invalidateUndo() {
        lock.lock()
        _lastCorrection = nil
        lock.unlock()
        lastFocus = nil
    }
    /// Only punctuation and spaces immediately following an automatic
    /// correction belong to its undo record. Never extend across Enter or Tab.
    func extendUndo(_ suffix: String) -> Bool {
        guard !suffix.isEmpty, suffix.allSatisfy({ " !?…\u{a0}".contains($0) }) else { return false }
        lock.lock()
        defer { lock.unlock() }
        guard var record = _lastCorrection, !record.isManual,
              record.originalTrailing.count + suffix.count <= 8 else { return false }
        record.originalTrailing += suffix
        record.correctedText += suffix
        _lastCorrection = record
        return true
    }

    var onAbort: (() -> Void)?
    var onRevert: ((String) -> Void)?
    @discardableResult
    func performCorrection(originalWrong: String, originalTrailing: String = "",
                           corrected: String, fromLayout: KeyboardLayout,
                           toLayout: KeyboardLayout, playSound: Bool,
                           trailingKey: (code: CGKeyCode, flags: CGEventFlags)? = nil,
                           isManual: Bool = false) -> Bool {
        guard !isCorrecting, let focus = Focus.capture(),
              layoutManager.available(toLayout) else { return false }
        let record = LastCorrection(originalWrongText:originalWrong, originalTrailing:originalTrailing,
                                    correctedText:corrected,fromLayout:fromLayout,toLayout:toLayout,
                                    timestamp:Date(),isManual:isManual)
        start(focus:focus, record:record, undo:false, playSound:playSound, trailingKey:trailingKey)
        return true
    }

    @discardableResult
    func revertLastCorrection() -> Bool {
        guard !isCorrecting, let last = lastCorrection, !last.isManual,
              let focus = lastFocus, focus.valid(), layoutManager.available(last.fromLayout) else { return false }
        start(focus:focus, record:last, undo:true, playSound:false, trailingKey:nil)
        return true
    }

    // One main-runloop transaction. Only the fallback uses synthesized delete
    // events. Never repeat an AX write whose result is uncertain.
    private func start(focus: Focus, record: LastCorrection, undo: Bool, playSound: Bool,
                       trailingKey: (code: CGKeyCode, flags: CGEventFlags)?) {
        invalidateUndo()
        lock.lock()
        _isCorrecting = true
        lock.unlock()
        let old = undo ? record.correctedText : record.originalWrongText
        let result = undo ? record.originalWrongText + record.originalTrailing : record.correctedText
        let target = undo ? record.fromLayout : record.toLayout
        let start = ProcessInfo.processInfo.systemUptime
        DispatchQueue.main.asyncAfter(deadline:.now()+0.008) {
            var success = false
            var method = "cancel"
            defer {
                let keys = self.takeQueuedKeys?(self.layoutManager.current() ?? target) ?? []
                if focus.valid() {
                    for item in keys {
                        guard focus.valid(checkField:false) else { break }
                        switch item {
                        case .text(let str): self.postUnicode(str,tag:Self.replayEventUserData)
                        case .key(let code,let flags): self.postKey(virtualKey:code,modifiers:flags,tag:Self.replayEventUserData)
                        }
                    }
                }
                if !success { self.onAbort?() }
                self.lock.lock()
                self._isCorrecting = false
                self.lock.unlock()
                let ms = Int((ProcessInfo.processInfo.systemUptime-start)*1000)
                Diag.log("correction \(method) complete=\(success) ms=\(ms) queued=\(keys.count)")
            }
            guard focus.valid() else { return }
            let previous = self.layoutManager.current()
            guard previous == target || self.layoutManager.switchTo(target) else {
                if focus.valid(), !undo { self.postUnicode(record.originalTrailing) }
                return
            }
            guard focus.valid() else { return }
            let replacement = focus.replaceSuffix(old,with:result)
            switch replacement {
            case .done: method="accessibility"
            case .abort:
                if focus.valid() {
                    if let previous, previous != target { self.layoutManager.switchTo(previous) }
                    if !undo && !record.originalTrailing.isEmpty { self.postUnicode(record.originalTrailing) }
                }
                return
            case .fallback, .webKeys:
                guard focus.valid() else { return }
                method = replacement == .webKeys ? "web-keys" : "keys"
                for _ in old {
                    guard focus.valid(checkField:false) else { return }
                    self.postKey(virtualKey:CGKeyCode(kVK_Delete),modifiers:[])
                }
                guard focus.valid() else { return }
                // Chromium treats a multi-character keyboard event as a
                // single key. Keep the stream ordered, with one event per character.
                for character in result {
                    guard focus.valid(checkField:false) else { return }
                    self.postUnicode(String(character))
                }
            }
            if let key = trailingKey {
                guard focus.valid() else { return }
                self.postKey(virtualKey:key.code,modifiers:key.flags)
            } else if !undo && !record.isManual {
                self.lock.lock()
                self._lastCorrection = record
                self.lock.unlock()
                self.lastFocus = focus
            }
            success = true
            if undo {
                self.onRevert?(record.originalWrongText)
                StatsStore.shared.recordRevert()
            }
            else {
                if !record.isManual { StatsStore.shared.recordCorrection() }
                NotificationCenter.default.post(name:.autoSwitcherDidCorrect,object:nil)
                if playSound { NSSound(named:NSSound.Name("Tink"))?.play() }
            }
        }
    }

    private func postKey(virtualKey: CGKeyCode, modifiers: CGEventFlags,
                         tag: Int64 = AutoCorrector.syntheticEventUserData) {
        guard let source = CGEventSource(stateID: .combinedSessionState) else { return }
        if let down = CGEvent(keyboardEventSource: source, virtualKey: virtualKey, keyDown: true) {
            down.flags = modifiers
            down.setIntegerValueField(.eventSourceUserData, value: tag)
            down.post(tap: .cghidEventTap)
        }
        if let up = CGEvent(keyboardEventSource: source, virtualKey: virtualKey, keyDown: false) {
            up.flags = modifiers
            up.setIntegerValueField(.eventSourceUserData, value: tag)
            up.post(tap: .cghidEventTap)
        }
    }

    private func postUnicode(_ string: String,
                             tag: Int64 = AutoCorrector.syntheticEventUserData) {
        guard let source = CGEventSource(stateID: .combinedSessionState) else { return }
        // IMPORTANT: keyboardSetUnicodeString does not strictly guarantee that
        // the source bytes are copied before the call returns — in practice it
        // sometimes holds the pointer alive. If we let the Swift Array fall
        // out of scope (end of withUnsafeBufferPointer closure) before .post()
        // runs, the pointer becomes dangling and the next post() invocation
        // can segfault in the kernel-side input synthesis path.
        //
        // The user hit exactly this crash on the "ktq → лей" correction.
        //
        // Fix: keep the utf16 array alive across .post() by doing the WHOLE
        // sequence (setUnicode + post) inside the closure scope. We also use
        // a separate fresh array for the up-event so its pointer also stays
        // valid for the duration of its .post() call.
        guard !string.isEmpty else { return }
        if string.utf16.count > 16 {
            for ch in string { if String(ch).utf16.count <= 16 { postUnicode(String(ch),tag:tag) } }
            return
        }
        let utf16Down = Array(string.utf16)
        if let down = CGEvent(keyboardEventSource: source, virtualKey: 0, keyDown: true) {
            down.setIntegerValueField(.eventSourceUserData, value: tag)
            down.flags = []
            utf16Down.withUnsafeBufferPointer { buf in
                down.keyboardSetUnicodeString(stringLength: utf16Down.count, unicodeString: buf.baseAddress)
                down.post(tap: .cghidEventTap)
            }
        }
        let utf16Up = Array(string.utf16)
        if let up = CGEvent(keyboardEventSource: source, virtualKey: 0, keyDown: false) {
            up.setIntegerValueField(.eventSourceUserData, value: tag)
            up.flags = []
            utf16Up.withUnsafeBufferPointer { buf in
                up.keyboardSetUnicodeString(stringLength: utf16Up.count, unicodeString: buf.baseAddress)
                up.post(tap: .cghidEventTap)
            }
        }
        // Keep the arrays alive past the loop iteration explicitly. Swift's
        // optimizer can otherwise release the storage right after the closure.
        _ = utf16Down
        _ = utf16Up
    }
}
