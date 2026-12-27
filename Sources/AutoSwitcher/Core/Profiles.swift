import AppKit
import Carbon
import Combine

final class Profiles: ObservableObject {
    static let shared = Profiles()
    private let defaults = UserDefaults.standard
    @Published var modes: [String:String] = UserDefaults.standard.dictionary(forKey:"appModes") as? [String:String] ?? [:] {
        didSet { defaults.set(modes,forKey:"appModes") }
    }
    @Published var layouts: [String:String] = UserDefaults.standard.dictionary(forKey:"appLayouts") as? [String:String] ?? [:] {
        didSet { defaults.set(layouts,forKey:"appLayouts") }
    }
    var mode: TypingMode { modes[active].flatMap(TypingMode.init(rawValue:)) ?? .current }
    private(set) var active = ""
    var browser = false
    var editingDictionary = false {
        didSet { if editingDictionary != oldValue { onReset?(.dictionary) } }
    }
    var ignoreDictionary: Bool {
        editingDictionary && NSApp.isActive && NSApp.keyWindow != nil
    }
    private var beforeAddress: KeyboardLayout?
    private var pending: DispatchWorkItem?
    private var layoutManager: LayoutManager?
    var onReset: ((Diag.ContextEvent) -> Void)?
    private var enabled: Bool {
        defaults.bool(forKey: AppSettings.Keys.engineEnabled) && !PauseManager.shared.isPaused
            && !AppIgnoreList.isFrontmostAppIgnored() && mode != .disabled && !IsSecureEventInputEnabled()
    }
    func start(_ manager: LayoutManager) {
        layoutManager = manager
        NSWorkspace.shared.notificationCenter.addObserver(forName:NSWorkspace.didActivateApplicationNotification,
            object:nil,queue:.main) { [weak self] _ in self?.activate() }
        activate()
        let timer = Timer(timeInterval:0.35,repeats:true) { [weak self] _ in self?.checkBrowser() }
        RunLoop.main.add(timer,forMode:.common)
    }
    func activate() {
        pending?.cancel()
        beforeAddress = nil
        onReset?(.activation)
        active = NSWorkspace.shared.frontmostApplication?.bundleIdentifier ?? ""
        browser = ["com.apple.Safari","com.google.Chrome","com.microsoft.edgemac","org.mozilla.firefox","com.brave.Browser"].contains(active)
        let expected = active
        let work = DispatchWorkItem { [weak self] in
            guard let self, self.active == expected else { return }
            defer { self.pending = nil }
            guard self.enabled, let manager=self.layoutManager else { return }
            let pref = self.layouts[expected] ?? ""
            let id = pref == "remember" ? self.defaults.string(forKey:"lastLayout."+expected) : pref
            if let id, let layout = KeyboardLayout(rawValue:id), manager.current() != layout {
                _ = manager.switchTo(layout)
            }
            if pref == "remember", id == nil, let layout = manager.current() {
                self.defaults.set(layout.rawValue,forKey:"lastLayout."+expected)
            }
            manager.refreshKeyMapIfNeeded()
            self.checkBrowser()
        }
        pending = work
        DispatchQueue.main.asyncAfter(deadline:.now()+0.12,execute:work)
    }
    func changed(_ layout: KeyboardLayout?) {
        guard enabled, let layout else { return }
        if pending == nil, beforeAddress == nil, layouts[active] == "remember" {
            defaults.set(layout.rawValue,forKey:"lastLayout."+active)
        }
        if defaults.bool(forKey:"showCaretLanguage") { CaretBadge.shared.show(layout) }
    }
    var inAddress: Bool { beforeAddress != nil }
    private func checkBrowser() {
        guard browser, enabled, defaults.bool(forKey:"addressEnglish"),
              let manager=layoutManager, let field=Focus.capture()?.field else {
            beforeAddress = nil
            return
        }
        let role = Focus.attribute(field,kAXRoleAttribute) as? String
        let info = [kAXIdentifierAttribute,kAXDescriptionAttribute,kAXPlaceholderValueAttribute].compactMap {
            Focus.attribute(field,$0) as? String
        }.joined(separator:" ").lowercased()
        let address = ["AXTextField","AXComboBox"].contains(role ?? "") &&
            ["address and search","address bar","адресная строка","поиска и ввода","введите адрес","smart search","web address","urlbar","omnibox","location-bar","адрес и поиск"].contains(where: info.contains)
        if address, beforeAddress == nil, let old = manager.current() {
            beforeAddress = old
            onReset?(.address)
            if old != .english && !manager.switchTo(.english) { beforeAddress = nil }
        } else if !address, let old = beforeAddress {
            beforeAddress = nil
            onReset?(.address)
            if manager.current() == .english && old != .english { _ = manager.switchTo(old) }
        }
    }
}

final class CaretBadge {
    static let shared = CaretBadge()
    private var hide: DispatchWorkItem?
    private lazy var panel: NSPanel = {
        let p=NSPanel(contentRect:NSRect(x:0,y:0,width:42,height:24),
                      styleMask:[.nonactivatingPanel,.borderless],backing:.buffered,defer:true)
        p.level = .floating
        p.isOpaque = false
        p.ignoresMouseEvents = true
        p.hidesOnDeactivate = false
        p.backgroundColor = .clear
        p.collectionBehavior = [.canJoinAllSpaces,.fullScreenAuxiliary]
        return p
    }()
    func show(_ language: KeyboardLayout) {
        guard let focus = Focus.capture(), let field=focus.field, var range=focus.selectedRange,
              let value=AXValueCreate(.cfRange,&range) else { return }
        var result: CFTypeRef?
        var rect = CGRect.zero
        guard AXUIElementCopyParameterizedAttributeValue(field,kAXBoundsForRangeParameterizedAttribute as CFString,value,&result) == .success,
              let result, CFGetTypeID(result)==AXValueGetTypeID(),
              AXValueGetValue(result as! AXValue,.cgRect,&rect), rect.height > 0,
              let primary=NSScreen.screens.first else { return }
        let label=NSTextField(labelWithString:language.rawValue.uppercased())
        label.alignment = .center
        label.font = .boldSystemFont(ofSize:13)
        label.textColor = .white
        label.wantsLayer = true
        label.layer?.backgroundColor = NSColor.controlAccentColor.cgColor
        label.layer?.cornerRadius = 6
        panel.contentView = label
        panel.setFrameOrigin(NSPoint(x:rect.minX+6,y:primary.frame.maxY-rect.minY+6))
        panel.orderFrontRegardless()
        hide?.cancel()
        let work=DispatchWorkItem { [weak self] in self?.panel.orderOut(nil) }
        hide=work
        DispatchQueue.main.asyncAfter(deadline:.now()+0.65,execute:work)
    }
}
