//
//  main.swift — offline test harness for AutoSwitcher's detection core.
//
//  There is no XCTest target (the project builds with plain Command Line
//  Tools), so scripts/test.sh compiles this file together with the real
//  app sources via swiftc and runs it. NSSpellChecker and the TIS keyboard
//  APIs work from a command-line process, so this exercises the actual
//  dictionaries and the keyboard layouts enabled on this Mac.
//
//  The "live key map" section expects Apple's ABC/US + "Russian" layouts;
//  on a machine with "Russian – PC" the punctuation expectations differ.
//

import Foundation
import AppKit
import Carbon

var passed = 0
var failed = 0

func check(_ name: String, _ condition: Bool) {
    if condition { passed += 1; print("  PASS  \(name)") }
    else { failed += 1; print("* FAIL  \(name)") }
}

func expectWrong(_ word: String, _ layout: KeyboardLayout, _ expected: String, name: String? = nil) {
    let verdict = LayoutDetector.analyze(word: word, current: layout)
    switch verdict {
    case .looksWrong(let suggested, _):
        check(name ?? "\(word) (\(layout.rawValue)) → \(expected)", suggested == expected)
        if suggested != expected { print("        got: '\(suggested)'") }
    case .looksCorrect:
        check(name ?? "\(word) (\(layout.rawValue)) → \(expected)", false)
        print("        got: looksCorrect")
    }
}

func expectCorrect(_ word: String, _ layout: KeyboardLayout, name: String? = nil) {
    if case .looksWrong(let s, _) = LayoutDetector.analyze(word: word, current: layout) {
        check(name ?? "\(word) (\(layout.rawValue)) must stay untouched", false)
        print("        got: looksWrong('\(s)')")
    } else {
        check(name ?? "\(word) (\(layout.rawValue)) must stay untouched", true)
    }
}

print("== Fallback table (before the live map is built) ==")
check("fallback: ; → ж", LayoutDetector.convert(";", from: .english, to: .russian) == "ж")
check("fallback: ghbdtn → привет", LayoutDetector.convert("ghbdtn", from: .english, to: .russian) == "привет")
check("fallback: layout-specific '?' passes through", LayoutDetector.convert("?", from: .english, to: .russian) == "?")
check("fallback: layout-specific '/' passes through", LayoutDetector.convert("/", from: .english, to: .russian) == "/")

print("\n== LayoutManager.classify ==")
check("ABC → en", LayoutManager.classify(sourceID: "com.apple.keylayout.ABC") == .english)
check("US → en", LayoutManager.classify(sourceID: "com.apple.keylayout.US") == .english)
check("Russian → ru", LayoutManager.classify(sourceID: "com.apple.keylayout.Russian") == .russian)
check("RussianWin → ru", LayoutManager.classify(sourceID: "com.apple.keylayout.RussianWin") == .russian)
check("French → nil (old code could pick it for 'en')", LayoutManager.classify(sourceID: "com.apple.keylayout.French") == nil)
check("Ukrainian → nil", LayoutManager.classify(sourceID: "com.apple.keylayout.Ukrainian") == nil)
check("Belarusian → nil (old code could pick it for 'ru')", LayoutManager.classify(sourceID: "com.apple.keylayout.Belarusian") == nil)

print("\n== Live key map from the enabled layouts ==")
let lm = LayoutManager()
_ = lm.current()
lm.refreshKeyMapIfNeeded()
check("key V in RU → м", lm.character(forKeyCode: CGKeyCode(kVK_ANSI_V), shift: false, capsLock: false, in: .russian) == "м")
check("⇧V in RU → М", lm.character(forKeyCode: CGKeyCode(kVK_ANSI_V), shift: true, capsLock: false, in: .russian) == "М")
check("Caps V in RU → М", lm.character(forKeyCode: CGKeyCode(kVK_ANSI_V), shift: false, capsLock: true, in: .russian) == "М")
check("key ; in RU → ж", lm.character(forKeyCode: CGKeyCode(kVK_ANSI_Semicolon), shift: false, capsLock: false, in: .russian) == "ж")
check("key V in EN → v", lm.character(forKeyCode: CGKeyCode(kVK_ANSI_V), shift: false, capsLock: false, in: .english) == "v")
let shiftKeyD = CGKeyCode(kVK_ANSI_D)
let observedD = lm.current() == .english ? "d" : "в"
check("Shift consistent with physical D", lm.trackedLetter(observedD,key:shiftKeyD,flags:.maskShift) == observedD.uppercased())
check("uppercase already received", lm.trackedLetter("D",key:shiftKeyD,flags:.maskShift) == "D")
check("lowercase without Shift", lm.trackedLetter(observedD,key:shiftKeyD,flags:[]) == observedD)
check("Shift with Caps Lock", lm.trackedLetter(observedD,key:shiftKeyD,flags:[.maskShift,.maskAlphaShift]) == observedD)
check("different physical key", lm.trackedLetter("z",key:shiftKeyD,flags:.maskShift) == "z")
check("Shift punctuation", lm.trackedLetter("?",key:shiftKeyD,flags:.maskShift) == "?")
check("multi-character input", lm.trackedLetter("dz",key:shiftKeyD,flags:.maskShift) == "dz")
check("isTextKey(V)", LayoutManager.isTextKey(CGKeyCode(kVK_ANSI_V)))
check("isTextKey(Space)", LayoutManager.isTextKey(CGKeyCode(kVK_Space)))
check("!isTextKey(Delete)", !LayoutManager.isTextKey(CGKeyCode(kVK_Delete)))
check("!isTextKey(LeftArrow)", !LayoutManager.isTextKey(CGKeyCode(kVK_LeftArrow)))

print("\n== convert() mapping (Apple 'Russian' layout) ==")
check("ghbdtn → привет", LayoutDetector.convert("ghbdtn", from: .english, to: .russian) == "привет")
check(";bpym → жизнь", LayoutDetector.convert(";bpym", from: .english, to: .russian) == "жизнь")
check("ckj;yj → сложно", LayoutDetector.convert("ckj;yj", from: .english, to: .russian) == "сложно")
check("gj;fkeqcnf → пожалуйста", LayoutDetector.convert("gj;fkeqcnf", from: .english, to: .russian) == "пожалуйста")
check("Mac RU: ? stays ? (old table: → ,)", LayoutDetector.convert("?", from: .english, to: .russian) == "?")
check("Mac RU: / stays / (old table: → .)", LayoutDetector.convert("/", from: .english, to: .russian) == "/")
check("Mac RU: ^ (⇧6) → ,", LayoutDetector.convert("^", from: .english, to: .russian) == ",")
check("Mac RU: & (⇧7) → .", LayoutDetector.convert("&", from: .english, to: .russian) == ".")
check("Mac RU: \\ → ё", LayoutDetector.convert("\\", from: .english, to: .russian) == "ё")
check("Mac RU: ё → \\ (reverse)", LayoutDetector.convert("ё", from: .russian, to: .english) == "\\")
check("Mac RU: ` → ]", LayoutDetector.convert("`", from: .english, to: .russian) == "]")
check("руддщ → hello", LayoutDetector.convert("руддщ", from: .russian, to: .english) == "hello")
check("руддщю → hello.", LayoutDetector.convert("руддщю", from: .russian, to: .english) == "hello.")

print("\n== producesRussianLetter ==")
for ch in [";", ":", ",", "<", ".", ">", "[", "{", "]", "}", "'", "\"", "\\", "|"] {
    check("'\(ch)' buffers as letter key", LayoutDetector.producesRussianLetter(Character(ch)))
}
for ch in ["?", "/", " ", "!", "@", "(", ")", "=", "`", "~", "^", "&"] {
    check("'\(ch)' stays boundary", !LayoutDetector.producesRussianLetter(Character(ch)))
}

print("\n== EN mode: wrong-layout Russian ==")
expectWrong("ghbdtn", .english, "привет")
expectWrong(";bpym", .english, "жизнь", name: "Ж-bug: ;bpym → жизнь")
expectWrong("ckj;yj", .english, "сложно", name: "Ж-bug mid-word: ckj;yj → сложно")
expectWrong("vj;yj", .english, "можно")
expectWrong("cegth", .english, "супер")
expectWrong(";", .english, "ж", name: "standalone ';' → 'ж'")
expectWrong("yt", .english, "не")
expectWrong("gj", .english, "по")
expectCorrect("pf", .english, name: "pf is a known EN abbreviation — by design")
expectWrong(",sk", .english, "был", name: "б-key counts as a letter: ,sk → был")
expectWrong(",snm", .english, "быть", name: ",snm → быть")
expectWrong("nt,z", .english, "тебя", name: "nt,z → тебя")
expectWrong(";ehyfk", .english, "журнал", name: ";ehyfk → журнал")
expectWrong("cvjnhb", .english, "смотри")
for w in ["it's", "don't", "e.g.", "U.S.", "hello."] {
    expectCorrect(w, .english, name: "\(w) (en) untouched despite punctuation keys")
}

print("\n== EN mode: real English untouched ==")
for w in ["hello", "http", "https", "www", "myth", "test", "a", "I", "...", "hello,", "world;"] {
    expectCorrect(w, .english)
}

print("\n== RU mode: wrong-layout English ==")
expectWrong("руддщ", .russian, "hello")
expectWrong("ьщерук", .russian, "mother")
expectWrong("руддщю", .russian, "hello.", name: "hello. typed as руддщю")

print("\n== RU mode: real Russian untouched ==")
for w in ["привет", "жизнь", "уже", "привет,", "можно", "я", "ж", "мск", "ёлка"] {
    expectCorrect(w, .russian)
}

print("\n== WordChecker edge trimming ==")
check("isRussian(жизнь)", WordChecker.isRussian("жизнь"))
check("isRussian(привет,)", WordChecker.isRussian("привет,"))
check("isEnglish(hello;)", WordChecker.isEnglish("hello;"))
check("!isRussian(реез)", !WordChecker.isRussian("реез"))
check("!isEnglish(;bpym)", !WordChecker.isEnglish(";bpym"))

print("\n== SelectionConverter.convertDominant ==")
if let r = SelectionConverter.convertDominant("ghbdtn vbh") {
    check("'ghbdtn vbh' → 'привет мир' (ru)", r.converted == "привет мир" && r.target == .russian)
} else { check("'ghbdtn vbh' → 'привет мир' (ru)", false) }
if let r = SelectionConverter.convertDominant("руддщ цщкдв") {
    check("'руддщ цщкдв' → 'hello world' (en)", r.converted == "hello world" && r.target == .english)
} else { check("'руддщ цщкдв' → 'hello world' (en)", false) }
if let r = SelectionConverter.convertDominant(";bpym ghtrhfcyf") {
    check("Ж-keys selection → 'жизнь прекрасна'", r.converted == "жизнь прекрасна" && r.target == .russian)
} else { check("Ж-keys selection → 'жизнь прекрасна'", false) }
check("'12345' → nil", SelectionConverter.convertDominant("12345") == nil)
// Blind-typed "привет, как дела?" on Apple "Russian": comma is ⇧6, '?' is '?'.
if let r = SelectionConverter.convertDominant("ghbdtn^ rfr ltkf?") {
    check("sentence punctuation converts (Mac RU)", r.converted == "привет, как дела?" && r.target == .russian)
    if r.converted != "привет, как дела?" { print("        got: '\(r.converted)'") }
} else { check("sentence punctuation converts (Mac RU)", false) }

print("\n== UpdateChecker.isNewer ==")
check("1.4.1 > 1.4.0", UpdateChecker.isNewer("1.4.1", than: "1.4.0"))
check("1.10.0 > 1.9.1", UpdateChecker.isNewer("1.10.0", than: "1.9.1"))
check("2.0 > 1.9.9", UpdateChecker.isNewer("2.0", than: "1.9.9"))
check("!(1.4.0 > 1.4.0)", !UpdateChecker.isNewer("1.4.0", than: "1.4.0"))
check("!(1.3.9 > 1.4.0)", !UpdateChecker.isNewer("1.3.9", than: "1.4.0"))
check("1.4.0.1 > 1.4.0", UpdateChecker.isNewer("1.4.0.1", than: "1.4.0"))

print("\n== UpdateChecker.dmgURL ==")
let sampleRelease: [String: Any] = ["tag_name": "v9.9.9", "assets": [
    ["name": "notes.txt", "browser_download_url": "https://example.com/notes.txt"],
    ["name": "AutoSwitcher-9.9.9.dmg", "browser_download_url": "https://github.com/emkaraid/AutoSwitcher/releases/download/v9.9.9/AutoSwitcher-9.9.9.dmg"]
]]
check("picks the .dmg asset", UpdateChecker.dmgURL(in: sampleRelease)?.lastPathComponent == "AutoSwitcher-9.9.9.dmg")
check("no assets → nil (falls back to page)", UpdateChecker.dmgURL(in: ["tag_name": "v1"]) == nil)
check("non-https link rejected", UpdateChecker.dmgURL(in: ["assets": [["name": "a.dmg", "browser_download_url": "http://x/a.dmg"]]]) == nil)

if CommandLine.arguments.count == 3 {
    let candidate = URL(fileURLWithPath:CommandLine.arguments[1])
    let previous = URL(fileURLWithPath:CommandLine.arguments[2])
    func valid(_ version:String, _ current:String) -> Bool {
        do {
            try VerifiedUpdate.validate(candidate,version:version,installed:previous,currentVersion:current)
            return true
        } catch { return false }
    }
    check("signed upgrade",valid("2.0.5","2.0.4"))
    check("reject version mismatch",!valid("2.0.6","2.0.4"))
    check("reject same version",!valid("2.0.5","2.0.5"))
    check("reject downgrade",!valid("2.0.5","2.1.0"))
}

print("== 2.0.5 editing and context ==")
for ch in "дT5@.-/\\=+_#" {
    check("keep existing right continuation \(ch)", !Focus.endsWord(before:ch))
}
for ch in " \t\u{a0}\r!»)" {
    check("safe right delimiter \(ch)",Focus.endsWord(before:ch))
}
let anchor = Focus.Anchor(start:4,left:"doc ",right:"\n")
check("anchor accepts NBSP",anchor == Focus.Anchor(start:4,left:"doc\u{a0}",right:"\n"))
check("relocated word",anchor != Focus.Anchor(start:7,left:"doc ",right:"\n"))
check("changed left",anchor != Focus.Anchor(start:4,left:"log ",right:"\n"))
check("changed right",anchor != Focus.Anchor(start:4,left:"doc ",right:" "))
check("same suffix",Focus.joined(before:"рассказ установи",atStart:false,suffix:"ви") == "установи")
check("join at start",Focus.joined(before:"ghbdtn",atStart:true,suffix:"hbdtn") == "ghbdtn")
check("truncated",Focus.joined(before:"ghbdtn",atStart:false,suffix:"hbdtn") == nil)
check("wrong suffix",Focus.joined(before:"ghbdtn",atStart:true,suffix:"zzz") == nil)
check("following NBSP",Focus.joined(before:"abc\u{a0}ltkf",atStart:false,suffix:"tkf") == "ltkf")
for fragment in ["a@b", "d/b", "t_b", "7b", "a.b", String(repeating:"z",count:32)+"b"] {
    check("reject technical fragment",Focus.joined(before:fragment,atStart:true,suffix:"b") == nil)
}
var previous = PreviousWord("устано",boundary:"  ")!
previous.backspace()
check("one space left",!previous.matches("установи",suffix:"ви"))
previous.backspace()
check("removed both spaces",previous.matches("установи",suffix:"ви"))
check("ignore external prefix",!previous.matches("восстанови",suffix:"ви"))
previous.backspace()
check("after deleting one more letter",previous.matches("установи",suffix:"ови"))
check("no address",PreviousWord("test@example",boundary:" ") == nil)
check("no punctuation",PreviousWord("a",boundary:"? ") == nil)
for n in [33,40,130] {
    var long = WordBuffer()
    for _ in 0..<n { long.append("x") }
    check("discarded long word \(n)",long.discarded == n && long.text.isEmpty)
    for _ in 1..<n { long.dropLast() }
    check("still one character remaining \(n)",long.overflow && long.discarded == 1)
    long.dropLast()
    long.append("ltkf")
    check("new word after full deletion \(n)",!long.overflow && long.text == "ltkf")
}
expectCorrect("установи",.russian)
expectWrong("ltkf",.english,"дела")

print("== 2.0.4 word boundaries ==")
for ch in Array("оЯZy7_@./\\+-#~='’") + [Character("\u{200D}"), Character("\u{FFFD}")] {
    check("protect attached suffix after \(ch)", !Focus.startsWord(after:ch))
}
for ch in " \t\n\u{a0}\u{202F}(«“—!?" {
    check("allow new word after \(ch)", Focus.startsWord(after:ch))
}

print("== 2.0.3 regressions ==")
check("Word initial case",Focus.wordCapitalization("Привет ","привет "))
check("reject Word uppercase",!Focus.wordCapitalization("ПРИВЕТ ","привет "))
check("reject Word different suffix",!Focus.wordCapitalization("Пример ","привет "))
check("reject change without boundary",!Focus.wordCapitalization("Привет","привет"))
check("case changed means different suffix",!Focus.matches("HELLO", "hello"))
for suffix in ["+","/","#","~",".pptx",".xls",".7z",".heic",".pages","Report"] {
    var value = TypingPolicy.EarlyWord(original:"ghbdtn",source:.english)
    var kept = false
    for ch in suffix {
        if value.add(String(ch),protectNumbers:true,protectTechnical:true) { kept = true }
    }
    check("restore "+suffix, kept && value.original == "ghbdtn"+suffix)
}
var chain = TypingPolicy.Token()
chain.feed("a@b")
chain.backspace()
check("partial email still protected",chain.blocked)
chain.backspace()
check("address marker erased",!chain.blocked && chain.length == 1)
chain.backspace()
check("empty token",!chain.blocked && chain.length == 0)
chain.feed(String(repeating:"x",count:33))
chain.backspace()
check("overflow after Backspace",!chain.blocked)
let memory = SmartUndoManager()
memory.remember(word:"GhjDthrf")
check("full undo memory",memory.isRecentlyReverted("ghjdthrf"))
check("match undo prefix",memory.matchesRecentPrefix("ghjd"))
check("not other words",!memory.isRecentlyReverted("ghjd") && !memory.matchesRecentPrefix("ghjx"))
check("Я хочу",TypingPolicy.Initial("Z")?.correction("[jxe") == "Я хочу")
check("В москве",TypingPolicy.Initial("D")?.correction("vjcrdt") == "В москве")
check("keep English",TypingPolicy.Initial("D")?.correction("drive") == nil)
check("keep initials",TypingPolicy.Initial("C")?.correction("DNS") == nil)
check("keep I", TypingPolicy.Initial("I") == nil)
var buffer = WordBuffer()
buffer.append(String(repeating:"a",count:33))
check("overflow",buffer.overflow && buffer.text.isEmpty)
buffer.clear()
buffer.set("ghbd")
buffer.dropLast()
check("backspace",!buffer.overflow && buffer.text == "ghb")
var queue = PendingKeys()
for _ in 0..<64 { _ = queue.enqueue(CGKeyCode(kVK_ANSI_V),[]) }
check("queue cap",!queue.enqueue(CGKeyCode(kVK_ANSI_X),[]))
let drained=queue.drain(for:.russian,using:lm)
check("drain",drained.count == 64 && queue.items.isEmpty)
check("summary",UpdateChecker.summary("## Changes\n- new\nSHA-256 test") == "- new")
do {
    let fm = FileManager.default
    let tmp=fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try fm.createDirectory(at:tmp,withIntermediateDirectories:true)
    defer { try? fm.removeItem(at:tmp) }
    let log=tmp.appendingPathComponent("Logs/debug.log")
    check("create logs",Diag.append(Data([1]),at:log))
    try fm.removeItem(at:log.deletingLastPathComponent())
    check("recover after cleanup",Diag.append(Data([2]),at:log) && (try? Data(contentsOf:log)) == Data([2]))
    let current=tmp.appendingPathComponent("Current.app")
    let next=tmp.appendingPathComponent("Candidate.app")
    for item in [current,next] {
        try fm.createDirectory(at:item,withIntermediateDirectories:true)
        try Data(item.lastPathComponent.utf8).write(to:item.appendingPathComponent("info"))
    }
    func name(_ item:URL) -> String? { try? String(contentsOf:item.appendingPathComponent("info"),encoding:.utf8) }
    try VerifiedUpdate.backup(current,directory:tmp.appendingPathComponent("backups"))
    try VerifiedUpdate.backup(next,directory:tmp.appendingPathComponent("backups"))
    check("single backup",(try? fm.contentsOfDirectory(atPath:tmp.appendingPathComponent("backups").path)) == ["Previous.zip"])
    var preserve=false
    do {
        try VerifiedUpdate.swap(current,next,preserve:&preserve) {
            check("new ready to launch",name(current) == "Candidate.app")
            throw VerifiedUpdate.Failure.invalid
        }
        check("failed startup must throw",false)
    } catch VerifiedUpdate.Failure.invalid {
        check("failed startup restores old files",!preserve && name(current) == "Current.app")
    }
    try VerifiedUpdate.swap(current,next,preserve:&preserve) {}
    check("successful startup",!preserve && name(current) == "Candidate.app")
} catch { print(error); check("log and updater lifecycle",false) }

print("== 2.0.2 regressions ==")
for suffix in ["@", "_", "1", ".pdf", ".docx", ".jpg", ".dmg", ".ru"] {
    var early = TypingPolicy.EarlyWord(original:"ghbdtn",source:.english)
    var restored = false
    for ch in suffix {
        if early.add(String(ch),protectNumbers:true,protectTechnical:true) { restored = true }
    }
    check("technical suffix "+suffix, restored && early.original == "ghbdtn"+suffix)
}
var early = TypingPolicy.EarlyWord(original:"ghbd",source:.english)
check("period alone can mean ю",!early.add(".",protectNumbers:true,protectTechnical:true))
early.removeLast()
check("prefix backspace",early.original == "ghbd")
check("digits preference",!early.add("1",protectNumbers:false,protectTechnical:true))
check("punctuation is not a technical suffix",!early.add("?",protectNumbers:true,protectTechnical:true))

print("== 2.0.1 regressions ==")
check("web trailing NBSP", Focus.matches("привет?\u{a0}", "привет? "))
check("reject different suffix", !Focus.matches("пример ", "привет "))
check("reject newline", !Focus.matches("привет\n", "привет "))
var afterLink = TypingPolicy.Token()
afterLink.feed("https://example.org/\u{a0}gjcvjnhb")
check("NBSP after URL", !afterLink.blocked)
expectWrong("gjcvjnhb",.english,"посмотри")
expectWrong("dybvfntkmyj",.english,"внимательно")
print("== 2.0 regressions ==")
for w in ["SQL","DNS","PDF","C","GPU","API","abc.pdf","GitHub"] { expectCorrect(w,.english) }
for w in ["ГРП","ПДФ","НДС","МПа","СНТ","ФНС","ШРП","ГОСТ"] { expectCorrect(w,.russian) }
func tap(_ keys:[(Int,CGEventFlags)]) -> Bool {
    var state=ModifierTap()
    var fired=false
    for (i,key) in keys.enumerated() {
        if state.update(key:key.0,flags:key.1,now:Double(i)*0.07,control:false) { fired=true }
    }
    return fired
}
check("option alone",tap([(kVK_Option,.maskAlternate),(kVK_Option,[])]))
check("shift up first",!tap([(kVK_Option,.maskAlternate),(kVK_Shift,[.maskShift,.maskAlternate]),(kVK_Shift,.maskAlternate),(kVK_Option,[])]))
check("shift down first",!tap([(kVK_Shift,.maskShift),(kVK_Option,[.maskShift,.maskAlternate]),(kVK_Shift,.maskAlternate),(kVK_Option,[])]))
for token in ["user@host.ru","https://example.org","a/b","C:/Users/abc",String(repeating:"x",count:33)] {
    var state=TypingPolicy.Token()
    state.feed(token)
    check("protected token "+token,state.blocked)
    state.feed(" ")
    check("reset after whitespace",!state.blocked)
}
check("early ghbd", TypingPolicy.candidate("ghbd",from:.english,minimum:4,context:nil)=="прив")
check("early рудд", TypingPolicy.candidate("рудд",from:.russian,minimum:4,context:nil)=="hell")
for w in ["str","thro","hell","www","https","good","SQL","stri"] {
    check("avoid prefix "+w,TypingPolicy.candidate(w,from:.english,minimum:4,context:nil)==nil)
}
check("sensitivity",TypingPolicy.candidate("ghbd",from:.english,minimum:6,context:nil)==nil)
check("case",SelectionConverter.changeRegister("Привет!")=="ПРИВЕТ!")
check("bad host",UpdateChecker.dmgURL(in:["tag_name":"v9.9.9","assets":[["name":"AutoSwitcher-9.9.9.dmg","browser_download_url":"https://other.invalid/b.dmg"]]])==nil)
WordChecker.probe()
check("both dictionaries respond",WordChecker.healthy)
check("manual policy",!TypingMode.manual.automatic)
check("off policy",!TypingMode.disabled.automatic)

print("\n=================================")
print("PASSED: \(passed)   FAILED: \(failed)")
exit(failed == 0 ? 0 : 1)
