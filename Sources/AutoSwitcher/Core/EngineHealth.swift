import AppKit
import Combine

/// In-memory status only. No user text or document titles.
final class EngineHealth: ObservableObject {
    static let shared = EngineHealth()
    weak var monitor: KeyboardMonitor?
    weak var manager: LayoutManager?
    enum Action { case idle, corrected, reverted, kept, skipped, manual }
    @Published var last:Action = .idle
    @Published private(set) var logging = false
    @Published private(set) var checked:Date?
    @Published private(set) var layoutsReady = false

    func recordLogging(_ ok:Bool) {
        if ok != logging { logging = ok }
    }
    func check() {
        WordChecker.probe()
        manager?.invalidateSources()
        manager?.refreshKeyMapIfNeeded()
        layoutsReady = manager?.available(.english) == true && manager?.available(.russian) == true
        Diag.ensureLog { [weak self] _ in self?.checked = Date() }
    }

    func actionLabel(ru:Bool) -> String {
        switch last {
        case .idle: return "—"
        case .corrected: return ru ? "Автоисправление" : "Auto-correction"
        case .reverted: return ru ? "Отмена исправления" : "Undo"
        case .kept: return ru ? "Восстановлен исходный ввод" : "Restored input"
        case .skipped: return ru ? "Замена пропущена" : "Skipped"
        case .manual: return ru ? "Ручной перевод" : "Manual conversion"
        }
    }
}
