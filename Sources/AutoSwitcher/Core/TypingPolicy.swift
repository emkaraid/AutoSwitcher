import Foundation
import Carbon

enum TypingMode: String, CaseIterable {
    case careful, smart, manual, disabled
    static var current: TypingMode {
        TypingMode(rawValue: UserDefaults.standard.string(forKey:"typingMode") ?? "") ?? .careful
    }
    var automatic: Bool { self == .careful || self == .smart }
}

struct ModifierTap {
    private var held = false
    private var began: TimeInterval?
    mutating func cancel() { began = nil }
    mutating func update(key: Int, flags: CGEventFlags, now: TimeInterval, control: Bool) -> Bool {
        let mask: CGEventFlags = control ? .maskControl : .maskAlternate
        let validKey = control ? [kVK_Control,kVK_RightControl] : [kVK_Option,kVK_RightOption]
        let down = flags.contains(mask)
        defer { held = down }
        let other = flags.intersection([.maskShift,.maskControl,.maskCommand,.maskAlternate,.maskSecondaryFn]).subtracting(mask)
        guard other.isEmpty, validKey.contains(key) else { cancel(); return false }
        if down {
            began = held ? nil : now
            return false
        }
        defer { cancel() }
        return held && began.map { (0..<0.5).contains(now - $0) } == true
    }
}

enum TypingPolicy {
    static let technical = Set("гро грп гсн шрп пнд ндс снт фнс пдф рпг гост сп снип мпа кпа кВт рф пэ ду ту ип ооо мм км см кг руб млн шт ст ст. sql dns pdf ftp http https ssh vpn api ip url www npm html js css app txt png jpg gif doc docx xlsx dwg dxf cad rar zip mac os usb gpu cpu usd gb git src ru com org net xml json tcp udp".lowercased().split(separator:" ").map(String.init))

    static func protected(_ word: String, enabled: Bool = true) -> Bool {
        guard enabled else { return false }
        let core = word.trimmingCharacters(in: .punctuationCharacters)
        if technical.contains(core.lowercased()) { return true }
        let letters = core.filter(\.isLetter)
        if !letters.isEmpty && letters.count <= 6 && letters.allSatisfy(\.isUppercase) { return true }
        if core.contains(where: \.isLowercase) && core.dropFirst().contains(where: \.isUppercase) { return true }
        if core.contains("."), let ext = core.split(separator:".").last,
           technical.contains(ext.lowercased()) { return true }
        return false
    }

    /// Reconstruct only the open word, from its physical keys. A period
    /// alone is ambiguous (the Russian letter ю), so wait for an extension.
    struct EarlyWord {
        var original: String
        let source: KeyboardLayout

        mutating func removeLast() {
            if !original.isEmpty { original.removeLast() }
        }

        mutating func add(_ key: String, protectNumbers: Bool, protectTechnical: Bool) -> Bool {
            guard key.count == 1, let c = key.first, !c.isWhitespace else { return false }
            original += key
            if c.isNumber && protectNumbers { return true }
            guard source == .english else { return false }
            if "@_=".contains(c) { return true }
            guard protectTechnical, let dot = original.lastIndex(of:".") else { return false }
            let ext = original[original.index(after:dot)...].lowercased()
            return !ext.isEmpty && (TypingPolicy.technical.contains(ext) ||
                ["csv","md","swift","py","js","ts","heic","webp","jpeg","mp3","mp4","mov","dmg","org","io","dev"].contains(ext))
        }
    }

    // Only keep structural context until whitespace. Never persist the input.
    struct Token {
        var blocked = false
        var length = 0
        mutating func feed(_ text: String) {
            for c in text {
                if c.isWhitespace { self = Token(); continue }
                length += 1
                if length > 32 || "@/_#=+~".contains(c) || (c == "\\" && length == 1) { blocked = true }
            }
        }
    }

    // Local prefix index + n-grams, deliberately conservative. The candidate must
    // be a prefix of a known continuation, and absent in the source language.
    static let ru = "привет приветствие здравствуйте здравствуй спасибо пожалуйста добрый доброе доброго сегодня завтра хорошо сейчас конечно можно должен нужно нужно сделать посмотреть когда потому очень сообщение написать проверка проверить журнал проект программа приложение работает работу работает документы документ раскладка переключение исправить компьютер время тебя меня будем может почему слово письмо ответ вопрос здесь будет который чтобы если готово вместе отправить телефон номер адрес просто русский английский давай давайте смотри сделать настройки ошибка получить изменения обновление версия сложно замечательно жизнь прекрасно прекрасна".split(separator:" ").map(String.init)
    static let en = "hello world please thanks thank good morning evening message document project program application welcome email address keyboard layout switch language check update version software computer system settings about work working where when could would should today tomorrow because again number example information support english russian write time change correct another password current return first right free letters words help test testing between through street strong string structure development".split(separator:" ").map(String.init)
    struct Index {
        var prefixes = Set<String>(), grams = Set<String>()
        init(_ words: [String]) {
            for word in words {
                for n in 1...word.count { prefixes.insert(String(word.prefix(n))) }
                for i in 0..<max(0,word.count - 2) { grams.insert(String(word.dropFirst(i).prefix(3))) }
            }
        }
    }
    static let russian = Index(ru), english = Index(en)
    static func candidate(_ word: String, from: KeyboardLayout, minimum: Int, context: KeyboardLayout?) -> String? {
        guard word.count >= minimum, word.count <= 12, word.allSatisfy(\.isLetter),
              !protected(word) else { return nil }
        let source = from == .english ? english : russian
        let dest = from == .english ? russian : english
        let lower = word.lowercased()
        let result = LayoutDetector.convert(word, from: from, to: from == .english ? .russian : .english)
        guard dest.prefixes.contains(result.lowercased()), !source.prefixes.contains(lower) else { return nil }
        let uncommon = (0..<(lower.count-2)).filter { !source.grams.contains(String(lower.dropFirst($0).prefix(3))) }.count
        let required = context == from ? 3 : 2
        guard uncommon >= required else { return nil }
        return result
    }
}
