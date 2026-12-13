//
//  Detector.swift — решает, набрано ли слово не в той раскладке.
//
//  Правило простое: слово конвертируется в другую раскладку, и если
//  набранное НЕ является словом своего языка, а конвертированное —
//  является (проверяет системный словарь macOS), значит раскладка была
//  не та. Однобуквенные слова решаются по короткому списку предлогов.
//

import AppKit

extension NSLock {
    @inline(__always) func locked<T>(_ body: () -> T) -> T {
        lock(); defer { unlock() }
        return body()
    }
}

// MARK: - Таблица соответствия клавиш EN ↔ RU

enum KeyTable {
    /// Запасная таблица (буквы одинаковы во всех вариантах ЙЦУКЕН).
    /// Настоящая строится из включённых раскладок в Layouts.refreshKeyMap().
    private static let fallback: [Character: Character] = {
        let en = Array("qwertyuiop[]asdfghjkl;'zxcvbnm,.QWERTYUIOP{}ASDFGHJKL:\"ZXCVBNM<>")
        let ru = Array("йцукенгшщзхъфывапролджэячсмитьбюЙЦУКЕНГШЩЗХЪФЫВАПРОЛДЖЭЯЧСМИТЬБЮ")
        var d: [Character: Character] = [:]
        for (e, r) in zip(en, ru) { d[e] = r }
        return d
    }()

    private static let lock = NSLock()
    private static var enToRu: [Character: Character] = fallback
    private static var ruToEn: [Character: Character] = Dictionary(uniqueKeysWithValues: fallback.map { ($1, $0) })

    static func install(_ pairs: [(Character, Character)]) {
        var forward: [Character: Character] = [:]
        var backward: [Character: Character] = [:]
        for (e, r) in pairs {
            if forward[e] == nil { forward[e] = r }
            if backward[r] == nil { backward[r] = e }
        }
        lock.locked {
            enToRu = forward
            ruToEn = backward
        }
    }

    /// Текст, набранный в раскладке `from`, как он выглядел бы в другой.
    static func convert(_ text: String, from: Layout) -> String {
        let table = lock.locked { from == .en ? enToRu : ruToEn }
        return String(text.map { table[$0] ?? $0 })
    }

    /// Клавиша, которая в русской раскладке даёт букву (; → ж, , → б, [ → х).
    /// Такие символы — часть слова, а не его граница.
    static func isRussianLetterKey(_ ch: Character) -> Bool {
        guard let r = lock.locked({ enToRu[ch] }) else { return false }
        return r.isLetter
    }
}

// MARK: - Алфавиты

enum Script {
    static func isLatin(_ s: Unicode.Scalar) -> Bool {
        (0x41...0x5A).contains(s.value) || (0x61...0x7A).contains(s.value)
    }
    static func isCyrillic(_ s: Unicode.Scalar) -> Bool {
        (0x0400...0x04FF).contains(s.value)
    }
    /// Раскладка, в которой слово было набрано, по его буквам.
    /// nil — если букв нет или алфавиты смешаны.
    static func layout(of word: String) -> Layout? {
        var lat = 0, cyr = 0
        for s in word.unicodeScalars {
            if isLatin(s) { lat += 1 } else if isCyrillic(s) { cyr += 1 }
        }
        if lat > 0 && cyr == 0 { return .en }
        if cyr > 0 && lat == 0 { return .ru }
        return nil
    }
}

// MARK: - Словарь macOS

enum Spell {
    /// Слово известно словарю языка. Знаки по краям отбрасываются.
    static func known(_ word: String, _ lang: Layout) -> Bool {
        var w = Substring(word)
        while let f = w.first, !f.isLetter { w.removeFirst() }
        while let l = w.last, !l.isLetter { w.removeLast() }
        guard w.count >= 2 else { return false }
        let range = NSSpellChecker.shared.checkSpelling(
            of: String(w), startingAt: 0, language: lang == .en ? "en" : "ru",
            wrap: false, inSpellDocumentWithTag: 0, wordCount: nil)
        return range.length == 0
    }

    /// Если словаря языка нет, checkSpelling считает верным всё подряд —
    /// тогда словарные проверки бессмысленны и опасны.
    static let isReliable: Bool = {
        known("привет", .ru) && known("hello", .en)
            && !known("щшгзхъ", .ru) && !known("qxzvbk", .en)
    }()
}

// MARK: - Детектор

enum Detector {
    private static let ruVowels = Set("аеёиоуыэюяАЕЁИОУЫЭЮЯ")
    private static let enVowels = Set("aeiouyAEIOUY")

    /// Однобуквенные слова, которые встречаются в обычном тексте.
    private static let enSingles: Set<String> = ["a", "A", "i", "I"]
    private static let ruSingles: Set<String> = [
        "я", "Я", "в", "В", "у", "У", "с", "С", "к", "К",
        "о", "О", "и", "И", "а", "А", "ж", "Ж"
    ]

    /// Команды и сокращения, которые никогда не исправляем.
    static let builtinExceptions: Set<String> = [
        "ls", "cd", "rm", "mv", "cp", "ln", "cat", "git", "gh", "npm", "npx", "pnpm",
        "yarn", "bun", "ssh", "scp", "sudo", "vim", "vi", "nano", "brew", "pip", "uv",
        "grep", "rg", "curl", "wget", "mkdir", "pwd", "echo", "make", "node", "py",
        "python", "docker", "kubectl", "tmux", "zsh", "bash", "sh", "env", "jq", "fd",
        "ok", "ок", "ps", "df", "du", "kill", "chmod", "chown", "tar", "zip", "unzip",
        "xcode", "swift", "claude", "pr", "ci", "cd..", "lol", "ty", "thx"
    ]

    /// Исправленное слово или nil, если трогать не надо.
    static func analyze(_ word: String, typedIn layout: Layout) -> String? {
        guard !word.isEmpty, word.count <= 40 else { return nil }
        if builtinExceptions.contains(word.lowercased()) { return nil }
        if word.contains(where: { $0.isNumber }) { return nil }

        let scalars = word.unicodeScalars
        let hasLat = scalars.contains(where: Script.isLatin)
        let hasCyr = scalars.contains(where: Script.isCyrillic)
        if hasLat && hasCyr { return nil }
        if layout == .en && hasCyr { return nil }
        if layout == .ru && hasLat { return nil }

        let target = layout.other
        let converted = KeyTable.convert(word, from: layout)
        guard converted != word else { return nil }

        // Одна буква: «f» → «а», «z» → «я», «ш» → «i».
        if word.count == 1 {
            let mine = layout == .en ? enSingles : ruSingles
            let theirs = layout == .en ? ruSingles : enSingles
            return !mine.contains(word) && theirs.contains(converted) ? converted : nil
        }

        guard Spell.isReliable, isPlausible(converted, in: target) else { return nil }
        guard Spell.known(converted, target) else { return nil }

        // Конвертированное — настоящее слово. Исправляем, если набранное
        // словом своего языка не является или в нём нет ни одной гласной.
        if !Spell.known(word, layout) { return converted }
        let vowels = layout == .en ? enVowels : ruVowels
        let letters = word.filter { $0.isLetter }
        if letters.count >= 2 && !letters.contains(where: { vowels.contains($0) }) {
            return converted
        }
        return nil
    }

    /// Все буквы — из алфавита целевого языка, и есть хотя бы одна гласная.
    private static func isPlausible(_ text: String, in lang: Layout) -> Bool {
        let letters = text.filter { $0.isLetter }
        guard letters.count >= 2 else { return false }
        let scriptOK = letters.unicodeScalars.allSatisfy(lang == .en ? Script.isLatin : Script.isCyrillic)
        let vowels = lang == .en ? enVowels : ruVowels
        return scriptOK && letters.contains(where: { vowels.contains($0) })
    }
}
