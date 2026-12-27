//
//  main.swift — end-to-end test for the INSTALLED, RUNNING AutoSwitcher.
//
//  Opens its own window with a plain NSTextView (all of macOS's own
//  autocorrect / substitutions disabled so they can't interfere), then
//  types into it with real key-down/up CGEvents — exactly what a keyboard
//  produces — and checks what AutoSwitcher turned the text into.
//
//  Safety: before EVERY keystroke the driver verifies that this app is
//  frontmost and its test window is key. If the user clicks elsewhere the
//  run aborts at once, so nothing is ever typed into another application.
//
//  Run via scripts/e2e.sh. It starts this binary as a CHILD process on
//  purpose: macOS then attributes the posted key events to the parent
//  (which holds Accessibility), whereas an app launched through `open`
//  would be its own "responsible process" without that permission.
//

import AppKit
import Carbon

// MARK: - Test app

// Simulate editors where AX identifies the field but cannot read a range.
final class LimitedText: NSTextView {
    override func accessibilityString(for range: NSRange) -> String? { nil }
}

final class Harness: NSObject, NSApplicationDelegate {
    var window: NSWindow!
    var textView: NSTextView!
    let outPath: String
    var report: [String] = []
    var passed = 0, failed = 0
    var aborted = false
    let source = CGEventSource(stateID: .hidSystemState)

    init(outPath: String) { self.outPath = outPath }

    func applicationDidFinishLaunching(_ n: Notification) {
        guard CGPreflightPostEventAccess() else {
            aborted=true
            report.append("Cannot post test events. No changes made.")
            writeReport()
            NSApp.terminate(nil)
            return
        }
        _ = keyFor
        buildMenu()
        window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 560, height: 220),
                          styleMask: [.titled], backing: .buffered, defer: false)
        window.title = "AutoSwitcher E2E — please don't touch the keyboard"
        let area = window.contentView!.bounds.insetBy(dx:12,dy:12)
        textView = CommandLine.arguments.contains("--limited") ? LimitedText(frame:area) : NSTextView(frame:area)
        textView.isRichText = false
        textView.font = .systemFont(ofSize: 18)
        textView.isAutomaticSpellingCorrectionEnabled = false
        textView.isAutomaticTextReplacementEnabled = false
        textView.isAutomaticQuoteSubstitutionEnabled = false
        textView.isAutomaticDashSubstitutionEnabled = false
        textView.isAutomaticTextCompletionEnabled = false
        textView.isContinuousSpellCheckingEnabled = false
        textView.isGrammarCheckingEnabled = false
        textView.enabledTextCheckingTypes = 0
        window.contentView!.addSubview(textView)
        window.center()
        window.makeKeyAndOrderFront(nil)
        window.makeFirstResponder(textView)
        NSApp.activate(ignoringOtherApps: true)

        Thread.detachNewThread { [self] in
            Thread.sleep(forTimeInterval: 1.0)
            runAll()
            DispatchQueue.main.async { NSApp.terminate(nil) }
        }
    }

    /// ⌘C / ⌘V / ⌘A only work through the main menu's key equivalents.
    func buildMenu() {
        let main = NSMenu()
        let appItem = NSMenuItem(); main.addItem(appItem)
        appItem.submenu = NSMenu()
        let editItem = NSMenuItem(); main.addItem(editItem)
        let edit = NSMenu(title: "Edit")
        edit.addItem(withTitle: "Copy", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        edit.addItem(withTitle: "Paste", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        edit.addItem(withTitle: "Select All", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        editItem.submenu = edit
        NSApp.mainMenu = main
    }

    // MARK: Safety + primitives

    func ensureFocus() -> Bool {
        if aborted { return false }
        let ok = DispatchQueue.main.sync {
            NSWorkspace.shared.frontmostApplication?.processIdentifier == getpid()
                && window.isKeyWindow && window.firstResponder === textView
        }
        if !ok {
            aborted = true
            report.append("ABORTED: test window lost focus — stopped typing immediately")
        }
        return ok
    }

    /// A modifier key going down/up, as a real keyboard reports it: a
    /// separate flagsChanged event. Without these the system never learns
    /// the modifier is held (wrong characters) or released (stuck ⌥⇧).
    func modifier(_ code: Int, flags: CGEventFlags) {
        let e = CGEvent(keyboardEventSource: source, virtualKey: CGKeyCode(code), keyDown: true)!
        e.type = .flagsChanged
        e.flags = flags
        e.post(tap: .cghidEventTap)
        Thread.sleep(forTimeInterval: 0.015)
    }

    /// Press `code` like a human: modifiers down first, key down/up, then
    /// modifiers up in reverse order.
    func post(_ code: CGKeyCode, flags: CGEventFlags = []) {
        guard ensureFocus() else { return }
        let mods: [(Int, CGEventFlags)] = [
            (kVK_Option, .maskAlternate), (kVK_Shift, .maskShift)
        ].filter { flags.contains($0.1) }
        var held: CGEventFlags = []
        for (key, flag) in mods { held.insert(flag); modifier(key, flags: held) }
        for down in [true, false] {
            let e = CGEvent(keyboardEventSource: source, virtualKey: code, keyDown: down)!
            e.flags = held
            e.post(tap: .cghidEventTap)
        }
        for (key, flag) in mods.reversed() { held.remove(flag); modifier(key, flags: held) }
    }

    /// Type the keycaps of `keys` (as printed on a US keyboard) at `interval`.
    func typeKeys(_ keys: String, interval: TimeInterval = 0.045) {
        for ch in keys {
            if aborted { return }
            guard let (code, shift) = keyFor[ch] else {
                report.append("  ! no key for '\(ch)'"); continue
            }
            post(code, flags: shift ? .maskShift : [])
            Thread.sleep(forTimeInterval: interval)
        }
    }

    func optionTap() {
        guard ensureFocus() else { return }
        modifier(kVK_Option, flags: .maskAlternate)
        Thread.sleep(forTimeInterval: 0.08)
        modifier(kVK_Option, flags: [])
    }

    /// Wait until the field changes from `before` (async work such as ⌥⇧R).
    func waitForChange(from before: String, timeout: TimeInterval) {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline && text == before { Thread.sleep(forTimeInterval: 0.1) }
    }

    var text: String { DispatchQueue.main.sync { textView.string } }

    /// Fresh field + fresh AutoSwitcher state (an arrow key resets its word
    /// buffer and "last word") + the starting layout for the case.
    func reset(layout: String) {
        guard ensureFocus() else { return }
        DispatchQueue.main.sync { textView.string = "" }
        post(CGKeyCode(kVK_LeftArrow))
        selectLayout(layout)
        Thread.sleep(forTimeInterval: 0.5)
    }

    func check(_ name: String, _ expected: String, settle: TimeInterval = 0.9) {
        if aborted { return }
        Thread.sleep(forTimeInterval: settle)
        guard !aborted else { return }
        let got = text
        if got == expected {
            passed += 1; report.append("  PASS  \(name)")
        } else {
            failed += 1; report.append("* FAIL  \(name)\n        expected: «\(expected)»\n        got:      «\(got)»")
        }
    }

    func checkLayout(_ name: String, _ expectedID: String) {
        guard !aborted else { return }
        let got = currentLayoutID()
        if got == expectedID { passed += 1; report.append("  PASS  \(name)") }
        else { failed += 1; report.append("* FAIL  \(name) — layout is \(got)") }
    }

    // MARK: Cases

    func snapshotClipboard() -> [NSPasteboardItem] {
        (NSPasteboard.general.pasteboardItems ?? []).map { item in
            let copy = NSPasteboardItem()
            for t in item.types { if let d = item.data(forType: t) { copy.setData(d, forType: t) } }
            return copy
        }
    }

    func runAll() {
        let original = currentLayoutID()
        let en = "com.apple.keylayout.ABC", ru = "com.apple.keylayout.Russian"
        var userClipboard: [NSPasteboardItem]?
        defer {
            // Give any in-flight ⌥⇧R time to finish its own restore first.
            Thread.sleep(forTimeInterval: 1.5)
            DispatchQueue.main.sync {
                let pb = NSPasteboard.general
                guard let userClipboard, pb.string(forType:.string) == "CLIPBOARD-SENTINEL" else { return }
                pb.clearContents()
                if !userClipboard.isEmpty { pb.writeObjects(userClipboard) }
            }
            if ensureFocus() { selectLayout(original) }
            writeReport()
        }

        if CommandLine.arguments.contains("--editing") {
            func seed(_ value: String, _ caret: Int? = nil) {
                guard ensureFocus() else { return }
                DispatchQueue.main.sync {
                    textView.string = value
                    textView.setSelectedRange(NSRange(location:caret ?? value.utf16.count, length:0))
                }
            }
            func back(_ count: Int) {
                for _ in 0..<count {
                    post(CGKeyCode(kVK_Delete))
                    Thread.sleep(forTimeInterval:0.027)
                }
            }
            func verify(_ name: String,_ expected: String,_ layout: String) {
                check(name,expected,settle:0.32)
                checkLayout(name + " layout",layout)
            }
            for (head,gap,rest,expected) in [("g"," k","hbdtn ","привет "),("l","  kb","tkf ","дела "),
                                              ("gh"," k","bdtn ","привет ")] {
                reset(layout:en)
                typeKeys(head+gap,interval:0.055)
                back(gap.count)
                // gh is itself recognized as the Russian abbreviation пр at Space.
                check("after backspacing second word",head == "gh" ? "пр" : head,settle:0.15)
                typeKeys(rest,interval:0.063)
                verify("resumed word "+head,expected,ru)
            }
            reset(layout:ru)
            typeKeys("ecnfyj d",interval:0.068)
            back(2)
            typeKeys("db yf vfr ",interval:0.045)
            verify("keep Russian after rejoining","установи на мак ",ru)

            reset(layout:en)
            typeKeys("g k")
            back(2)
            seed("foo")
            typeKeys("hbdtn ")
            verify("do not adopt editor changes","foohbdtn ",en)
            for n in [32,33,40] {
                reset(layout:en)
                typeKeys(String(repeating:"q",count:n),interval:0.011)
                back(n)
                check("clear \(n) characters","",settle:0.14)
                typeKeys("ltkf ")
                verify("next word after \(n)","дела ",ru)
            }
            for tail in ["tn","123","@mail.test","_demo",".pdf","/doc"] {
                reset(layout:en)
                seed(tail,0)
                typeKeys("ghbd",interval:0.082)
                verify("insertion before "+tail,"ghbd"+tail,en)
            }
            reset(layout:en)
            seed("name",0)
            typeKeys("ltkf ")
            verify("boundary correction before letters","ltkf name",en)
            reset(layout:en)
            seed(" мир",0)
            typeKeys("ghbdtn",interval:0.07)
            verify("safe right boundary","привет мир",ru)

            for (label,changed,caret) in [("attached","суперпривет ",12),("moved","other привет ",13),
                                           ("left","xyz привет ",11),("right","doc привет  note",11)] {
                reset(layout:en)
                seed("doc ")
                typeKeys("ghbdtn ",interval:0.063)
                check("before change "+label,"doc привет ",settle:0.36)
                seed(changed,caret)
                optionTap()
                verify("undo refuses "+label,changed,ru)
            }
            for changed in ["тестпров","xyz пров","longer пров"] {
                reset(layout:en)
                seed("doc ")
                typeKeys("ghjd",interval:0.080)
                check("before identifier restore","doc пров",settle:0.32)
                seed(changed)
                typeKeys("1")
                verify("identifier restore refuses changed context",changed+"1",ru)
            }
            reset(layout:en)
            seed("doc ")
            typeKeys("ghjdthrf123 ",interval:0.073)
            verify("normal identifier restore","doc ghjdthrf123 ",en)
            reset(layout:en)
            seed("doc  end",4)
            typeKeys("ltkf ")
            verify("normal edit in middle","doc дела  end",ru)
            optionTap()
            verify("undo in middle","doc ltkf  end",en)
            return
        }
        if CommandLine.arguments.contains("--suffix") {
            func seed(_ value: String) {
                guard ensureFocus() else { return }
                DispatchQueue.main.sync {
                    textView.string = value
                    textView.setSelectedRange(NSRange(location:value.utf16.count, length:0))
                }
            }
            let phrase = "Загрузи. "
            for resetMidword in [false,true] {
                reset(layout:ru)
                seed(phrase)
                typeKeys("ecnfyj",interval:0.065)
                if resetMidword {
                    post(CGKeyCode(kVK_LeftArrow))
                    post(CGKeyCode(kVK_RightArrow))
                }
                typeKeys("db ",interval:0.08)
                check(resetMidword ? "continued after caret move" : "continuous word",phrase+"установи ",settle:0.32)
                checkLayout("Russian after full word",ru)
                typeKeys("yf vfr ghjuhfvve",interval:0.060)
                check("whole phrase",phrase+"установи на мак программу",settle:0.35)
            }
            reset(layout:ru)
            seed("устано")
            typeKeys("db yf vfr ",interval:0.008)
            check("fast next word after suffix","установи на мак ",settle:0.65)
            checkLayout("Russian after fast input",ru)
            reset(layout:ru)
            seed("устано")
            typeKeys("db ")
            check("existing Russian prefix","установи ",settle:0.36)
            checkLayout("Russian after suffix",ru)
            reset(layout:en)
            seed("good")
            typeKeys("ghbdtn ")
            check("English text continued","goodghbdtn ",settle:0.35)
            reset(layout:ru)
            typeKeys("pfuhepb& ecnfyjdb yf vfr ghjuhfvve ",interval:0.040)
            check("continuous sentence with punctuation","загрузи. установи на мак программу ",settle:0.45)
            reset(layout:en)
            seed("word")
            typeKeys("ghbd",interval:0.1)
            check("early correction refused for suffix","wordghbd",settle:0.38)
            checkLayout("unchanged during typing",en)
            for prefix in ["id7","project_","dev@","~/","test.","тест","mixЯ","app-"] {
                reset(layout:en)
                seed(prefix)
                typeKeys("ghbdtn ",interval:0.065)
                check("attached suffix after \(prefix)",prefix+"ghbdtn ",settle:0.25)
                checkLayout("no temporary language left active",en)
            }
            reset(layout:en)
            seed("doc ")
            typeKeys("ghbdtn ",interval:0.09)
            check("early correction after space","doc привет ",settle:0.4)
            reset(layout:en)
            seed("слово\u{a0}")
            typeKeys("ltkf ")
            check("normal correction after NBSP","слово\u{a0}дела ",settle:0.35)
            reset(layout:en)
            seed("«")
            typeKeys("rfr ")
            check("after opening quote","«как ",settle:0.35)
            reset(layout:en)
            seed("new ")
            typeKeys("ghbdtn ")
            check("new word after space","new привет ",settle:0.35)
            return
        }
        if CommandLine.arguments.contains("--limited") {
            reset(layout:en)
            typeKeys("ltkf")
            DispatchQueue.main.sync { textView.string="Keep TEST"; textView.setSelectedRange(NSRange(location:9,length:0)) }
            typeKeys(" ")
            check("never delete unseen text","Keep TEST ",settle:0.4)
            checkLayout("no layout switch on refusal",en)
            reset(layout:en)
            typeKeys("rfr ")
            check("unreadable range preserves input","rfr ",settle:0.4)
            DispatchQueue.main.sync { textView.string="Keep TEST"; textView.setSelectedRange(NSRange(location:9,length:0)) }
            optionTap()
            check("no blind Option","Keep TEST",settle:0.4)
            return
        }
        if CommandLine.arguments.contains("--shift") {
            for pace in [0.065, 0.020, 0.10] {
                for (keys,expected) in [("D vjcrdt ","В москве "),("Z [jxe ","Я хочу "),
                                        ("C DNS ","C DNS "),("Z drive ","Z drive ")] {
                    reset(layout:en)
                    typeKeys(keys,interval:pace)
                    check("Shift \(keys) at \(pace)",expected,settle:0.35)
                    checkLayout("layout after Shift",expected == keys ? en : ru)
                }
            }
            return
        }
        if CommandLine.arguments.contains("--audit") {
            for keys in ["ghbdtn+work@example.org ","ghbdtn/test.txt ","ghbdtn.pptx ","ghbdtnReport ","ghbdtn.7z "] {
                for pace in [0.09,0.008] {
                    reset(layout:en)
                    typeKeys(keys,interval:pace)
                    check("keep \(keys) at \(pace)",keys,settle:0.38)
                    checkLayout("stay ABC",en)
                }
            }
            reset(layout:en)
            typeKeys("a@")
            post(CGKeyCode(kVK_Delete))
            post(CGKeyCode(kVK_Delete))
            typeKeys("ghbdtn ")
            check("cleared address","привет ",settle:0.4)
            for (keys,expected) in [("Z [jxe ","Я хочу "),("D vjcrdt ","В москве "),("C DNS ","C DNS "),("Z drive ","Z drive ")] {
                reset(layout:en)
                typeKeys(keys,interval:0.065)
                check("initial \(keys)",expected,settle:0.4)
            }
            reset(layout:en)
            typeKeys("ghjdthrf ",interval:0.09)
            check("early prefix","проверка ",settle:0.4)
            optionTap()
            check("whole word undo","ghjdthrf ",settle:0.4)
            typeKeys("ghjdthrf ",interval:0.09)
            check("full undo memory","ghjdthrf ghjdthrf ",settle:0.4)
            reset(layout:en)
            typeKeys("ghjdthrf ",interval:0.009)
            check("undo after cursor move","ghjdthrf ",settle:0.4)
            return
        }
        if CommandLine.arguments.contains("--regression") {
            let wait:TimeInterval=0.36
            func verify(_ name:String,_ expected:String) {check(name,expected,settle:wait)}
            func seed(_ t:String){
                guard ensureFocus() else {return}
                DispatchQueue.main.sync {textView.string=t;textView.setSelectedRange(NSRange(location:t.utf16.count,length:0))}
            }
            for pace in [0.008,0.008,0.008,0.008,0.015,0.015,0.045,0.08] {
                reset(layout:en)
                seed("📝 АБВ ")
                typeKeys("ghbdtn vbh ",interval:pace)
                verify("fast next word at \(pace)","📝 АБВ привет мир ")
            }
            reset(layout:en)
            typeKeys("rfr ")
            verify("boundary correction","как ")
            optionTap()
            verify("undo","rfr ")
            optionTap()
            verify("redo","как ")
            optionTap()
            verify("undo again","rfr ")
            reset(layout:en)
            typeKeys(",sk ")
            verify("comma key","был ")
            post(CGKeyCode(kVK_Delete))
            verify("delete space","был")
            optionTap()
            verify("Option after deleting space",",sk")
            reset(layout:en)
            typeKeys(";bpym ")
            verify("zh key","жизнь ")
            post(CGKeyCode(kVK_LeftArrow))
            optionTap()
            verify("cursor moved","жизнь ")
            reset(layout:en)
            typeKeys("ltkf")
            seed("other")
            typeKeys(" ")
            verify("changed text","other ")
            reset(layout:en)
            typeKeys("ltkf")
            guard ensureFocus() else { return }
            DispatchQueue.main.sync {
                let other = NSTextView(frame:textView.frame)
                other.isRichText=false
                other.isAutomaticSpellingCorrectionEnabled=false
                window.contentView!.addSubview(other)
                textView=other
                window.makeFirstResponder(other)
            }
            seed("prefix ltkf")
            typeKeys(" ")
            verify("second field ending with same letters","prefix ltkf ")
            reset(layout:en)
            // The first digit may arrive while the smart correction is in flight.
            for pause in [0.036, 0.039, 0.042, 0.045, 0.050] {
                typeKeys("ghbdtn",interval:0.008)
                Thread.sleep(forTimeInterval:pause - 0.008)
                typeKeys("123 ",interval:0.008)
                verify("digit during prefix correction at \(pause)","ghbdtn123 ")
                reset(layout:en)
            }
            typeKeys("ghbdtn@example.org ",interval:0.095)
            verify("email starts like word","ghbdtn@example.org ")
            reset(layout:en)
            typeKeys("ghjdthrf123 ",interval:0.09)
            verify("identifier starts like word","ghjdthrf123 ")
            reset(layout:en)
            typeKeys("ghbdtn.pdf ",interval:0.095)
            verify("filename starts like word","ghbdtn.pdf ")
            reset(layout:en)
            typeKeys("ghjdthrf ",interval:0.08)
            verify("word after smart prefix","проверка ")
            optionTap()
            verify("undo whole word","ghjdthrf ")
            typeKeys("ghjdthrf ",interval:0.09)
            verify("same immediately after undo","ghjdthrf ghjdthrf ")
            reset(layout:ru)
            typeKeys("hello ",interval:0.09)
            verify("reverse","hello ")
            optionTap()
            verify("reverse undo","руддщ ")
            reset(layout:en)
            typeKeys("ghbdtn? ",interval:0.01)
            verify("question + space","привет? ")
            optionTap()
            verify("undo question","ghbdtn? ")
            return
        }
        if CommandLine.arguments.contains("--smart") {
            reset(layout:en); typeKeys("ghbd")
            check("smart before space","прив")
            checkLayout("smart changes layout",ru)
            typeKeys("tn ")
            check("smart continues","привет ")
            reset(layout:ru); typeKeys("hello", interval:0.012)
            check("smart reverse","hello")
            reset(layout:en); typeKeys("good ")
            check("ordinary English in smart mode","good ")
            return
        }
        if CommandLine.arguments.contains("--option") {
            reset(layout:en)
            let prefix="https://docs.example.org/\u{a0}"
            DispatchQueue.main.sync {textView.string=prefix;textView.setSelectedRange(NSRange(location:prefix.utf16.count,length:0))}
            typeKeys("gjcvjnhb ",interval:0.082)
            check("phrase after link",prefix+"посмотри ")
            optionTap()
            check("Option after smart word and space",prefix+"gjcvjnhb ")
            reset(layout:en); typeKeys("ghbdtn? ",interval:0.012)
            check("question with space","привет? ")
            optionTap()
            check("undo question with space","ghbdtn? ")
            reset(layout:en); typeKeys("ghbctn ")
            optionTap()
            check("manual last","присет ")
            // The previous undo protects the start of ghbdtn for 30 s.
            reset(layout:en); typeKeys("ghbd")
            check("keep prefix of cancelled question","ghbd")
            reset(layout:en); typeKeys("ghjd")
            check("early","пров")
            optionTap()
            check("undo early","ghjd")
            return
        }
        if CommandLine.arguments.contains("--extra") {
            reset(layout:en); typeKeys("e nt,z ;ehyfk ;t tcnm? ")
            check("sentence with punctuation","у тебя журнал же есть? ")
            reset(layout:en); typeKeys("aaa AAA ")
            check("repeated letters","aaa AAA ")
            reset(layout:en); typeKeys("user@ghbdtn.com /ghbdtn file.pdf ")
            check("addresses and paths","user@ghbdtn.com /ghbdtn file.pdf ")
            reset(layout:en); typeKeys("ghbdtn")
            DispatchQueue.main.sync { textView.string="target"; textView.setSelectedRange(NSRange(location:6,length:0)) }
            typeKeys(" ")
            check("do not replace changed text","target ")
            reset(layout:en); typeKeys("ghbdtn")
            post(CGKeyCode(kVK_Return))
            check("optional correction on Enter","привет\n")
            optionTap()
            check("Option after correction on Enter","привет\n")
            for flags:CGEventFlags in [[],.maskShift] {
                reset(layout:en)
                typeKeys("ltkf")
                DispatchQueue.main.sync { textView.string="Keep TEST"; textView.setSelectedRange(NSRange(location:9,length:0)) }
                post(CGKeyCode(kVK_Return),flags:flags)
                check("return preserved after refusal \(flags.rawValue)","Keep TEST\n",settle:0.45)
            }
            reset(layout:en)
            DispatchQueue.main.sync { textView.string="Hello"; textView.selectAll(nil) }
            post(CGKeyCode(kVK_ANSI_U),flags:[.maskAlternate,.maskShift])
            check("change selected case","HELLO")
            return
        }
        report.append("== basic corrections (start in ABC) ==")
        reset(layout: en); typeKeys("ghbdtn ");      check("ghbdtn␣ → привет␣", "привет ")
        checkLayout("layout switched to Russian after the correction", ru)
        reset(layout: en); typeKeys("ghbdtn? ");     check("ghbdtn?␣ → привет?␣ (Mac RU keeps ?)", "привет? ")
        reset(layout: en); typeKeys(";bpym ");       check(";bpym␣ → жизнь␣ (Ж key)", "жизнь ")
        reset(layout: en); typeKeys(",sk ");         check(",sk␣ → был␣ (Б key counts as a letter)", "был ")
        reset(layout: en); typeKeys("hello world "); check("real English stays: hello world␣", "hello world ")
        reset(layout: ru); typeKeys("hello ");       check("RU layout: руддщ␣ → hello␣", "hello ")

        report.append("== fast typing during a correction (type-ahead) ==")
        reset(layout: en); typeKeys("ghbdtn vbh ", interval: 0.008)
        check("ghbdtn vbh␣ at 8 ms/key → привет мир␣", "привет мир ", settle: 1.5)
        reset(layout: en); typeKeys("rfr ltkf? ", interval: 0.008)
        check("rfr ltkf?␣ at 8 ms/key → как дела?␣", "как дела? ", settle: 1.5)

        report.append("== ⌥ Option tap ==")
        reset(layout: en); typeKeys("ghbd"); optionTap(); Thread.sleep(forTimeInterval: 0.6); typeKeys("tn ")
        check("ghbd ⌥ tn␣ → привет␣ (convert word mid-typing)", "привет ")
        reset(layout: en); typeKeys("ghbctn "); optionTap()
        check("uncorrected ghbctn␣ ⌥ → присет␣ (convert last word)", "присет ")
        optionTap()
        check("second ⌥ toggles it back → ghbctn␣", "ghbctn ")
        reset(layout: en); typeKeys("cegth "); Thread.sleep(forTimeInterval: 0.7); optionTap()
        check("cegth␣ → супер␣, then ⌥ reverts WITH the space → cegth␣", "cegth ")
        checkLayout("layout back to ABC after the revert", en)

        reset(layout:en); typeKeys("ghbdtn ")
        Thread.sleep(forTimeInterval:0.6)
        post(CGKeyCode(kVK_Return))
        optionTap()
        check("Enter clears undo","привет \n")
        reset(layout: en); typeKeys("SQL DNS PDF "); check("technical terms", "SQL DNS PDF ")
        reset(layout: en); typeKeys("ghbd")
        guard ensureFocus() else { return }
        modifier(kVK_Option,flags:.maskAlternate)
        modifier(kVK_Shift,flags:[.maskAlternate,.maskShift])
        modifier(kVK_Shift,flags:.maskAlternate)
        modifier(kVK_Option,flags:[])
        check("shift released first does not trigger Option","ghbd")
        report.append("== ⌥⇧R on a selection ==")
        reset(layout: en)
        guard ensureFocus() else { return }
        let pb = NSPasteboard.general
        DispatchQueue.main.sync {
            userClipboard = snapshotClipboard()
            pb.clearContents(); pb.setString("CLIPBOARD-SENTINEL", forType: .string)
            textView.string = "ghbdtn vbh"; textView.selectAll(nil)
        }
        post(CGKeyCode(kVK_ANSI_R), flags: [.maskAlternate, .maskShift])
        waitForChange(from: "ghbdtn vbh", timeout: 5)
        check("selected 'ghbdtn vbh' ⌥⇧R → привет мир", "привет мир", settle: 1.0)
        let clip = DispatchQueue.main.sync { pb.string(forType: .string) }
        if clip == "CLIPBOARD-SENTINEL" { passed += 1; report.append("  PASS  clipboard restored after ⌥⇧R") }
        else { failed += 1; report.append("* FAIL  clipboard changed after ⌥⇧R") }

        guard ensureFocus(), clip == "CLIPBOARD-SENTINEL" else { return }
        reset(layout: en)
        DispatchQueue.main.sync {
            textView.string = "abc"; textView.setSelectedRange(NSRange(location: 3, length: 0))
            pb.clearContents(); pb.setString("CLIPBOARD-SENTINEL", forType: .string)
        }
        post(CGKeyCode(kVK_ANSI_R), flags: [.maskAlternate, .maskShift])
        Thread.sleep(forTimeInterval: 2.0)
        let clip2 = DispatchQueue.main.sync { pb.string(forType: .string) }
        if clip2 == "CLIPBOARD-SENTINEL" && text == "abc" {
            passed += 1; report.append("  PASS  ⌥⇧R with no selection changes neither text nor clipboard")
        } else {
            failed += 1; report.append("* FAIL  ⌥⇧R with no selection: text «\(text)», clipboard check failed")
        }

        report.append("== Backspace right after a correction ==")
        reset(layout: en); typeKeys("cfvjktn "); Thread.sleep(forTimeInterval: 0.7)
        post(CGKeyCode(kVK_Delete))
        let afterBackspace = { () -> String in Thread.sleep(forTimeInterval: 0.9); return self.text }()
        check("plain backspace", "самолет", settle:0.1)
        report.append("  INFO  самолет␣ then ⌫ → «\(afterBackspace)» "
                      + "(«самолет» = plain delete of the space; «cfvjktn » = Smart Undo is on)")
    }

    func writeReport() {
        report.append("")
        report.append(aborted ? "RESULT: ABORTED (\(passed) passed, \(failed) failed before abort)"
                              : "RESULT: \(passed) passed, \(failed) failed")
        try? report.joined(separator: "\n").write(toFile: outPath, atomically: true, encoding: .utf8)
    }
}

let out = CommandLine.arguments.dropFirst().first ?? "/tmp/autoswitcher-e2e.txt"
let app = NSApplication.shared
app.setActivationPolicy(.regular)
let harness = Harness(outPath: out)
app.delegate = harness
app.run()
