import AppKit
import Carbon

guard AXIsProcessTrusted(), CGPreflightPostEventAccess(), CommandLine.arguments.count == 2, let pid = Int32(CommandLine.arguments[1]) else { exit(2) }
let app=AXUIElementCreateApplication(pid)
func attr(_ e:AXUIElement,_ k:String)->CFTypeRef? {
 var raw:CFTypeRef?
 guard AXUIElementCopyAttributeValue(e,k as CFString,&raw) == .success else {return nil}
 return raw
}
func field() -> AXUIElement {
 guard NSWorkspace.shared.frontmostApplication?.processIdentifier==pid,let win=attr(app,kAXFocusedWindowAttribute),
       (attr(win as! AXUIElement,kAXTitleAttribute) as? String)?.contains("AutoSwitcher QA Local")==true,
       let obj=attr(app,kAXFocusedUIElementAttribute),
       attr(obj as! AXUIElement,kAXRoleAttribute) as? String == "AXTextArea" else {print("lost test focus");exit(3)}
 return obj as! AXUIElement
}
func value()->String { (attr(field(),kAXValueAttribute) as? String ?? "-").replacingOccurrences(of:"\u{a0}",with:" ") }
_=field()
guard value()=="sample ghbdtn" else {print("no test string");exit(4)}
func state(){
 var r=CFRange()
 if let raw=attr(field(),kAXSelectedTextRangeAttribute),AXValueGetValue(raw as! AXValue,.cfRange,&r){print("caret",r.location,r.length)}
}
let source=CGEventSource(stateID:.hidSystemState)
func key(_ key:CGKeyCode,flags:CGEventFlags=[]){
 _=field()
 for down in [true,false] {
  let e=CGEvent(keyboardEventSource:source,virtualKey:key,keyDown:down)!
  e.flags=flags
  e.post(tap:.cghidEventTap)
 }
 RunLoop.main.run(until:Date().addingTimeInterval(0.10))
}
func option(){
 for flag: CGEventFlags in [.maskAlternate,[]] {
  _=field()
  let e=CGEvent(keyboardEventSource:source,virtualKey:CGKeyCode(kVK_Option),keyDown:true)!
  e.type = .flagsChanged
  e.flags=flag
  e.post(tap:.cghidEventTap)
  RunLoop.main.run(until:Date().addingTimeInterval(0.10))
 }
 RunLoop.main.run(until:Date().addingTimeInterval(0.40))
}

let original=currentLayoutID()
let en="com.apple.keylayout.ABC"
func clear(){
 selectLayout(en);RunLoop.main.run(until:Date().addingTimeInterval(0.25))
 key(CGKeyCode(kVK_ANSI_A),flags:.maskCommand)
 key(CGKeyCode(kVK_Delete))
 selectLayout(en); RunLoop.main.run(until:Date().addingTimeInterval(0.38))
 guard value().trimmingCharacters(in:.whitespacesAndNewlines).isEmpty else {print("uncleared",value().count);selectLayout(original);exit(5)}
}
func type(_ s:String){
 for c in s {
  guard let (code,shift) = keyFor[c] else {exit(7)}
  if shift { modifier(kVK_Shift,.maskShift) }
  key(code,flags:shift ? .maskShift : [])
  if shift { modifier(kVK_Shift,[]) }
 }
 RunLoop.main.run(until:Date().addingTimeInterval(0.43))
}
var failed=0
func check(_ name:String,_ expected:String){
 let got=value()
 let expectedLayout = expected.unicodeScalars.contains(where: { (0x0400...0x04FF).contains($0.value) }) ? "com.apple.keylayout.Russian" : en
 let success = got == expected && currentLayoutID() == expectedLayout
 if !success {failed+=1}
 var range=CFRange(location:0,length:got.utf16.count)
 var result:CFTypeRef?
 let st=AXUIElementCopyParameterizedAttributeValue(field(),kAXStringForRangeParameterizedAttribute as CFString,AXValueCreate(.cfRange,&range)!,&result)
 if st.rawValue == 0, let v=result as? String {print("range vs value",v.replacingOccurrences(of:"\u{a0}",with:" ") == got, v.utf16.count)}
 print(name,success ? "PASS":"FAIL",got.count,currentLayoutID())
 state()
}
func modifier(_ code:Int, _ flags:CGEventFlags) {
 _=field()
 let e=CGEvent(keyboardEventSource:source,virtualKey:CGKeyCode(code),keyDown:true)!
 e.type = .flagsChanged
 e.flags=flags
 e.post(tap:.cghidEventTap)
 RunLoop.main.run(until:Date().addingTimeInterval(0.025))
}
func shortcut(_ delay: Double = 0.85){
 let count = NSPasteboard.general.changeCount
 modifier(kVK_Option,.maskAlternate)
 modifier(kVK_Shift,[.maskAlternate,.maskShift])
 key(CGKeyCode(kVK_ANSI_R),flags:[.maskAlternate,.maskShift])
 modifier(kVK_Shift,.maskAlternate)
 modifier(kVK_Option,[])
 RunLoop.main.run(until:Date().addingTimeInterval(delay))
 print("clipboard writes", NSPasteboard.general.changeCount-count)
}
func selectAll(){
 key(CGKeyCode(kVK_ANSI_A),flags:.maskCommand)
 var r=CFRange()
 guard let raw=attr(field(),kAXSelectedTextRangeAttribute),AXValueGetValue(raw as! AXValue,.cfRange,&r),r.length == value().utf16.count, r.length>0 else {print("no selection");selectLayout(original);exit(6)}
}
selectLayout(en)
RunLoop.main.run(until:Date().addingTimeInterval(0.4))
key(CGKeyCode(kVK_LeftArrow),flags:.maskShift)
for _ in 1...5 {key(CGKeyCode(kVK_LeftArrow),flags:.maskShift)}
state()
shortcut()
check("selected word","sample привет")
clear()
type("ghbctn")
selectAll()
shortcut()
check("full selection","присет")
for delay in [0.09,0.20,0.53] {
 clear()
 type("ghbctn")
 selectAll()
 shortcut(delay)
 print("layout at",delay,currentLayoutID(), "replaced",value()=="присет")
 key(CGKeyCode(kVK_ANSI_V))
 RunLoop.main.run(until:Date().addingTimeInterval(0.60))
 check("continued typing after \(delay)","присетм")
}
clear()
type("ctqxfc ")
check("regular word","сейчас ")
option()
check("Option","ctqxfc ")
option()
check("repeat Option","сейчас ")
clear()
type("ghbdtn+work@example.org ")
check("address","ghbdtn+work@example.org ")
clear()
type("ghbdtn/test.txt ")
check("path","ghbdtn/test.txt ")
clear()
selectLayout("com.apple.keylayout.Russian")
RunLoop.main.run(until:Date().addingTimeInterval(0.45))
type("ecnfyj")
key(CGKeyCode(kVK_LeftArrow))
key(CGKeyCode(kVK_RightArrow))
type("db ")
check("Russian suffix after caret move","установи ")
type("yf vfr ")
check("continue after Russian suffix","установи на мак ")
clear()
type("good")
key(CGKeyCode(kVK_LeftArrow))
key(CGKeyCode(kVK_RightArrow))
type("ghbdtn ")
check("English suffix after caret move","goodghbdtn ")
for tail in ["tn","123","@mail.test","_demo"] {
 clear()
 type(tail)
 for _ in tail { key(CGKeyCode(kVK_LeftArrow)) }
 type("ghbd")
 check("insert before "+tail,"ghbd"+tail)
}
clear()
selectLayout("com.apple.keylayout.Russian")
RunLoop.main.run(until:Date().addingTimeInterval(0.45))
type("ecnfyj d")
key(CGKeyCode(kVK_Delete))
key(CGKeyCode(kVK_Delete))
type("db yf vfr ")
check("rejoin Russian suffix","установи на мак ")
clear()
type("g k")
key(CGKeyCode(kVK_Delete))
key(CGKeyCode(kVK_Delete))
type("hbdtn ")
check("rejoin after deleting next word","привет ")
selectLayout(original)
print("failures",failed)
exit(failed == 0 ? 0 : 1)
