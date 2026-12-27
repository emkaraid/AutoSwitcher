//
//  SmartUndoManager.swift
//  AutoSwitcher
//
//  Phase 8: If the user hits Backspace within 2 seconds of an auto-correction,
//  revert: delete the corrected word, switch layout back, retype the original
//  text the user actually pressed. Also tracks a short "do not auto-correct"
//  memory so we don't immediately re-correct the same word.
//

import Foundation

final class SmartUndoManager {

    private let window: TimeInterval = 2.0
    private let lock = NSLock()
    private var recentlyRevertedWords: [Int: Date] = [:]
    private var recentPrefixes: [Int:Date] = [:]
    private let recentMemory: TimeInterval = 30

    /// Should the next backspace, posted by the user, be eaten and translated
    /// into a "revert last correction"? Looks at the corrector's last entry.
    func shouldHandleBackspace(corrector: AutoCorrector) -> Bool {
        guard let last = corrector.lastCorrection else { return false }
        return Date().timeIntervalSince(last.timestamp) <= window
    }

    /// Record a word that was just reverted so the engine knows not to
    /// re-correct it on the next keystroke.
    func remember(word: String) {
        lock.lock(); defer { lock.unlock() }
        let normalized = word.lowercased()
        let now = Date()
        recentlyRevertedWords[normalized.hashValue] = now
        // Suppress tentative switches only. At a boundary a different
        // continuation sharing those first few keys can still be corrected.
        for n in 4..<min(13, max(4, normalized.count + 1)) {
            recentPrefixes[String(normalized.prefix(n)).hashValue] = now
        }
        // Garbage-collect old entries.
        let cutoff = Date().addingTimeInterval(-recentMemory)
        recentPrefixes = recentPrefixes.filter { $0.value > cutoff }
        recentlyRevertedWords = recentlyRevertedWords.filter { $0.value > cutoff }
    }

    func isRecentlyReverted(_ word: String) -> Bool {
        lock.lock(); defer { lock.unlock() }
        guard let when = recentlyRevertedWords[word.lowercased().hashValue] else { return false }
        return Date().timeIntervalSince(when) <= recentMemory
    }

    func matchesRecentPrefix(_ word: String) -> Bool {
        lock.lock(); defer { lock.unlock() }
        guard let when = recentPrefixes[word.lowercased().hashValue] else { return false }
        return Date().timeIntervalSince(when) <= recentMemory
    }

    // MARK: - Auto-learn

    /// Recent reverts per word (case-insensitive). When the same word is
    /// reverted twice within `learnWindow` the engine auto-adds it to the
    /// Dictionary (if the auto-learn preference is on). The window matters:
    /// two accidental reverts a quarter of an hour apart are not a pattern.
    private var revertTimes: [Int: [Date]] = [:]
    private let learnWindow: TimeInterval = 10 * 60

    /// Record one more revert of `word` and return how many reverts of it
    /// happened within the learning window (including this one).
    func registerRevert(word: String) -> Int {
        lock.lock(); defer { lock.unlock() }
        let key = word.lowercased().hashValue
        let cutoff = Date().addingTimeInterval(-learnWindow)
        revertTimes = revertTimes.filter { ($0.value.last ?? .distantPast) > cutoff }
        var times = (revertTimes[key] ?? []).filter { $0 > cutoff }
        times.append(Date())
        revertTimes[key] = times
        return times.count
    }
}
