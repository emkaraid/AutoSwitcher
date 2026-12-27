import SwiftUI

extension TypingMode {
    var label: String {
        let ru=L10n.shared.isRussian
        switch self {
        case .careful: return ru ? "Осторожный" : "Careful"
        case .smart: return ru ? "Умный" : "Smart"
        case .manual: return ru ? "Ручной" : "Manual"
        case .disabled: return ru ? "Выключен" : "Off"
        }
    }
}

struct SettingsView: View {
    @ObservedObject private var l10n=L10n.shared
    @State private var page=0
    @AppStorage("typingMode") var mode="careful"
    @AppStorage("prefixLength") var minimum=4
    @AppStorage("protectTechnical") var technical=true
    @AppStorage("addressEnglish") var address=false
    @AppStorage("controlTap") var control=false
    @AppStorage("selectionKey") var key="R"
    @AppStorage("caseShortcut") var caseShortcut=false
    @AppStorage(AppSettings.Keys.smartUndoEnabled) var undo=false
    @AppStorage(AppSettings.Keys.ignoreWordsWithDigits) var digits=true
    @AppStorage(AppSettings.Keys.askBeforeAddToDict) var ask=true
    @AppStorage(AppSettings.Keys.optionTapEnabled) var option=true
    @AppStorage(AppSettings.Keys.correctOnEnter) var enter=false
    @AppStorage(AppSettings.Keys.convertSelectionEnabled) var convert=true
    @AppStorage(AppSettings.Keys.autoLearnEnabled) var learn=false
    @ObservedObject var stats=StatsStore.shared
    @EnvironmentObject private var permissions:PermissionsManager
    @ObservedObject private var health = EngineHealth.shared
    @State private var heartbeat = Date()
    @State var example=""
    @State var detailed=false
    private var ru:Bool { l10n.isRussian }
    private var titles:[String] {
        ru ? ["Основные","Переключение","Приложения","Словарь","Клавиши","Статистика","Диагностика","О программе"] :
             ["General","Switching","Applications","Dictionary","Shortcuts","Statistics","Diagnostics","About"]
    }
    private let icons=["gearshape","keyboard","app.badge","book.closed","command","chart.bar","stethoscope","info.circle"]
    var body: some View {
        HStack(spacing:0) {
            VStack(alignment:.leading,spacing:4) {
                Text("AutoSwitcher").font(.headline).padding(.bottom,12)
                ForEach(titles.indices,id:\.self) { i in
                    Button { page=i } label: {
                        HStack {
                            Image(systemName:icons[i]).frame(width:20).foregroundStyle(Color.accentColor)
                            Text(titles[i])
                            Spacer()
                        }.padding(8).background(page==i ? Color.accentColor.opacity(0.16) : .clear,in:RoundedRectangle(cornerRadius:7))
                        .contentShape(Rectangle())
                    }.buttonStyle(.plain)
                }
                Spacer()
                Text("v"+UpdateChecker.currentVersion).foregroundStyle(.secondary)
            }.padding(14).frame(width:190).background(.bar)
            Divider()
            VStack(alignment:.leading,spacing:0) {
                Text(titles[page]).font(.title2.bold()).padding([.top,.horizontal],20)
                content.frame(maxWidth:.infinity,maxHeight:.infinity)
            }
        }.frame(width:860,height:570)
    }
    @ViewBuilder private var content: some View {
        switch page {
        case 0: PreferencesView()
        case 2: AppExceptionsView()
        case 3: DictionaryView()
        default:
            Form {
                switch page {
                case 1: switching
                case 4: shortcuts
                case 5: statistics
                case 6: diagnostics
                default: about
                }
            }.formStyle(.grouped)
        }
    }
    @ViewBuilder private var switching: some View {
        Section {
            Picker(ru ? "Режим" : "Mode",selection:$mode) {
                ForEach([TypingMode.careful,.smart,.manual],id:\.self) { Text($0.label).tag($0.rawValue) }
            }.pickerStyle(.segmented)
            Text(ru ? "Осторожный ждёт пробела или знака. Умный распознаёт частые начала слов при наборе. В ручном режиме работают только горячие клавиши." : "Careful waits for a word boundary. Smart recognizes common prefixes while typing. Manual only responds to shortcuts.")
                .font(.callout).foregroundStyle(.secondary)
            Picker(ru ? "Чувствительность умного режима" : "Smart sensitivity",selection:$minimum) {
                ForEach([4,5,6],id:\.self) { n in Text(ru ? "От \(n) букв" : "\(n)+ letters").tag(n) }
            }
        }
        Section {
            Toggle(ru ? "Защищать сокращения и технические термины" : "Protect abbreviations and technical terms",isOn:$technical)
            Toggle(l10n.t("prefs.ignoreDigits"),isOn:$digits)
            Toggle(l10n.t("prefs.correctOnEnter"),isOn:$enter)
            Toggle(ru ? "Английский в адресной строке браузера" : "English in browser address bars",isOn:$address)
            Toggle(l10n.t("prefs.askAdd"),isOn:$ask)
            Toggle(l10n.t("prefs.autoLearn"),isOn:$learn)
        }
    }
    @ViewBuilder private var shortcuts: some View {
        Section {
            Toggle(ru ? "Отменять или переводить слово одиночным нажатием" : "Tap to undo or convert word",isOn:$option)
            Picker(ru ? "Клавиша" : "Tap key",selection:$control) {
                Text("⌥ Option").tag(false)
                Text("⌃ Control").tag(true)
            }.disabled(!option)
            Toggle(l10n.t("prefs.smartUndo"),isOn:$undo)
            Text(ru ? "Отмена доступна 30 секунд до следующего ввода. Если включена отмена по Backspace, она действует 2 секунды." : "Undo is available for 30 seconds until the next input. Optional Backspace undo lasts 2 seconds.").foregroundStyle(.secondary)
        }
        Section {
            Toggle(ru ? "Переводить выделенный текст" : "Convert selection",isOn:$convert)
            Picker(ru ? "Сочетание" : "Shortcut",selection:$key) {
                ForEach(["R","K","L"],id:\.self) { Text("⌥ ⇧ "+$0).tag($0) }
            }.disabled(!convert)
            Toggle(ru ? "Менять регистр выделения по ⌥ ⇧ U" : "Toggle selection case with ⌥ ⇧ U",isOn:$caseShortcut)
        }
    }
    @ViewBuilder private var statistics: some View {
        Section {
            LabeledContent(l10n.t("menu.statsToday"),value:String(stats.today))
            LabeledContent(l10n.t("menu.statsTotal").capitalized,value:String(stats.total))
        }.onAppear { stats.rollOverIfNeeded() }
        Section(ru ? "Последние 30 дней с исправлениями" : "Last 30 active days") {
            ForEach(stats.history.keys.sorted(by:>),id:\.self) { date in
                HStack {
                    Text(date).monospacedDigit()
                    ProgressView(value:Double(stats.history[date] ?? 0),total:Double(max(1,stats.history.values.max() ?? 1)))
                    Text(String(stats.history[date] ?? 0)).monospacedDigit()
                }
            }
        }
    }
    private func status(_ title:String, _ ok:Bool) -> some View {
        LabeledContent(title) {
            Label(ok ? "OK" : (ru ? "Проверить" : "Check"),
                  systemImage:ok ? "checkmark.circle.fill" : "exclamationmark.triangle")
                .foregroundStyle(ok ? Color.green : Color.orange)
        }
    }
    @ViewBuilder private var diagnostics: some View {
        let _ = heartbeat
        Section {
            let paused = PauseManager.shared.isPaused || !UserDefaults.standard.bool(forKey: AppSettings.Keys.engineEnabled)
            if paused {
                LabeledContent(ru ? "Перехват клавиатуры" : "Keyboard tap",value:ru ? "Остановлен" : "Stopped")
            } else {
                status(ru ? "Перехват клавиатуры" : "Keyboard tap",health.monitor?.tapReady == true)
            }
            status(l10n.t("perm.ax"),permissions.isAXTrusted)
            status(l10n.t("perm.im"),permissions.isInputMonitoringOK)
            status(ru ? "Русский словарь" : "Russian dictionary",WordChecker.russianReady)
            status(ru ? "Английский словарь" : "English dictionary",WordChecker.englishReady)
            status(ru ? "Обе раскладки доступны" : "Both layouts available",health.layoutsReady)
            status(ru ? "Запись журнала" : "Log writing",health.logging && FileManager.default.fileExists(atPath:Diag.path))
            let name = NSWorkspace.shared.frontmostApplication?.localizedName ?? "—"
            LabeledContent(ru ? "Активное приложение" : "Active app",value:name)
            let mode = AppIgnoreList.isFrontmostAppIgnored() ? TypingMode.disabled : Profiles.shared.mode
            LabeledContent(ru ? "Режим" : "Mode",value:mode.label)
            LabeledContent(ru ? "Последнее действие" : "Last action",value:health.actionLabel(ru:ru))
            HStack {
                Button(ru ? "Проверить работоспособность" : "Run self-test") { health.check() }
                Spacer()
                if let checked = health.checked { Text(checked,style:.time).foregroundStyle(.secondary) }
            }
        }.onAppear { health.check() }
        Section {
            TextField(ru ? "Попробуйте набрать ghbdtn и пробел" : "Try typing ghbdtn and a space",text:$example)
                .textFieldStyle(.roundedBorder)
            Text(ru ? "Поле использует действующий режим. Содержимое поля не сохраняется." : "Uses the active mode. This field is not saved.").foregroundStyle(.secondary)
            Button(ru ? "Очистить поле" : "Clear field") { example="" }
        }.onDisappear { example="" }
        Section {
            Toggle(l10n.t("prefs.verboseLog"),isOn:Binding(get:{detailed},set:{ detailed=$0; Diag.setDetailed($0) }))
                .onAppear { detailed=Diag.verboseEnabled }
                .onReceive(Timer.publish(every:1,on:.main,in:.common).autoconnect()) { now in detailed=Diag.verboseEnabled; heartbeat=now }
            Text(ru ? "В журнал попадают только технические события. Подробный режим отключается через 10 минут." : "Only technical events are recorded. Detailed mode expires after 10 minutes.").foregroundStyle(.secondary)
            HStack {
                Button(l10n.t("prefs.openLog")) {
                    Diag.ensureLog { ok in
                        if ok { NSWorkspace.shared.open(URL(fileURLWithPath:Diag.path)) }
                    }
                }
                Button(ru ? "Очистить журнал" : "Clear logs") { Diag.clear() }
            }
        }
    }
    @ViewBuilder private var about: some View {
        Section {
            LabeledContent("AutoSwitcher",value:UpdateChecker.currentVersion)
            Text(ru ? "Автоматическое переключение раскладки между английским и русским. Анализ выполняется на Mac." : "Automatic English and Russian layout switching. Text is analyzed on this Mac.")
            Button(l10n.t("menu.checkUpdates")) { UpdateChecker.checkNow() }
            Link("GitHub",destination:URL(string:"https://github.com/emkaraid/AutoSwitcher")!)
            Link(ru ? "История изменений" : "Release notes",destination:URL(string:"https://github.com/emkaraid/AutoSwitcher/releases")!)
        }
    }
}
