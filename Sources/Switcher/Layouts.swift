//
//  Layouts.swift — системные раскладки через Carbon TIS.
//  Все обращения к TIS — только с главного потока (select() сам туда переходит).
//

import AppKit
import Carbon

enum Layout: String {
    case en, ru
    var other: Layout { self == .en ? .ru : .en }
    var label: String { rawValue.uppercased() }
}

final class Layouts {
    static let shared = Layouts()

    /// Какой именно вариант раскладки пользователь выбирал последним
    /// (например «Русская» или «Русская – ПК») — на него и переключаемся.
    private var lastUsedID: [Layout: String] = [:]
    /// "enID|ruID", из которых построена текущая таблица KeyTable.
    private var keyMapPair: String?

    private static let canonical: [Layout: [String]] = [
        .en: ["com.apple.keylayout.ABC", "com.apple.keylayout.US", "com.apple.keylayout.British"],
        .ru: ["com.apple.keylayout.Russian", "com.apple.keylayout.RussianWin", "com.apple.keylayout.Russian-Phonetic"]
    ]

    static func classify(_ id: String) -> Layout? {
        if canonical[.ru]!.contains(id) { return .ru }
        if canonical[.en]!.contains(id) { return .en }
        let l = id.lowercased()
        if l.contains("russian") { return .ru }
        if l.contains("keylayout.us") || l.contains("keylayout.abc") || l.contains("british")
            || l.contains("english") || l.contains("australian") || l.contains("canadian") {
            return .en
        }
        return nil
    }

    // MARK: - Текущая раскладка и переключение

    func current() -> Layout? {
        guard let src = TISCopyCurrentKeyboardInputSource()?.takeRetainedValue(),
              let id = Self.id(of: src),
              let layout = Self.classify(id) else { return nil }
        lastUsedID[layout] = id
        return layout
    }

    @discardableResult
    func select(_ layout: Layout) -> Bool {
        if !Thread.isMainThread {
            return DispatchQueue.main.sync { self.select(layout) }
        }
        guard let src = source(for: layout) else { return false }
        return TISSelectInputSource(src) == noErr
    }

    // MARK: - Клавиши → символы

    /// Клавиши, которые печатают текст.
    static let textKeyCodes: [CGKeyCode] = [
        kVK_ANSI_Grave, kVK_ISO_Section,
        kVK_ANSI_1, kVK_ANSI_2, kVK_ANSI_3, kVK_ANSI_4, kVK_ANSI_5,
        kVK_ANSI_6, kVK_ANSI_7, kVK_ANSI_8, kVK_ANSI_9, kVK_ANSI_0,
        kVK_ANSI_Minus, kVK_ANSI_Equal,
        kVK_ANSI_Q, kVK_ANSI_W, kVK_ANSI_E, kVK_ANSI_R, kVK_ANSI_T, kVK_ANSI_Y,
        kVK_ANSI_U, kVK_ANSI_I, kVK_ANSI_O, kVK_ANSI_P,
        kVK_ANSI_LeftBracket, kVK_ANSI_RightBracket, kVK_ANSI_Backslash,
        kVK_ANSI_A, kVK_ANSI_S, kVK_ANSI_D, kVK_ANSI_F, kVK_ANSI_G, kVK_ANSI_H,
        kVK_ANSI_J, kVK_ANSI_K, kVK_ANSI_L, kVK_ANSI_Semicolon, kVK_ANSI_Quote,
        kVK_ANSI_Z, kVK_ANSI_X, kVK_ANSI_C, kVK_ANSI_V, kVK_ANSI_B, kVK_ANSI_N,
        kVK_ANSI_M, kVK_ANSI_Comma, kVK_ANSI_Period, kVK_ANSI_Slash,
        kVK_Space
    ].map { CGKeyCode($0) }

    private static let textKeySet = Set(textKeyCodes)
    static func isTextKey(_ code: CGKeyCode) -> Bool { textKeySet.contains(code) }

    /// Символ, который клавиша даёт в раскладке `layout` — независимо от того,
    /// какая раскладка включена сейчас.
    func character(keyCode: CGKeyCode, shift: Bool, capsLock: Bool, in layout: Layout) -> String? {
        guard let src = source(for: layout) else { return nil }
        return Self.translate(keyCode, shift: shift, capsLock: capsLock, source: src)
    }

    /// Строит таблицу EN↔RU из реально включённых раскладок: у «Русской»
    /// и «Русской – ПК» разная пунктуация и место у «ё».
    func refreshKeyMap() {
        guard let en = source(for: .en), let ru = source(for: .ru),
              let enID = Self.id(of: en), let ruID = Self.id(of: ru) else { return }
        let pair = enID + "|" + ruID
        guard pair != keyMapPair else { return }

        var pairs: [(Character, Character)] = []
        var seen = Set<Character>()
        for code in Self.textKeyCodes where code != CGKeyCode(kVK_Space) {
            for shift in [false, true] {
                guard let e = Self.translate(code, shift: shift, capsLock: false, source: en),
                      let r = Self.translate(code, shift: shift, capsLock: false, source: ru),
                      e.count == 1, r.count == 1,
                      let ec = e.first, let rc = r.first,
                      ec != rc, !seen.contains(ec) else { continue }
                seen.insert(ec)
                pairs.append((ec, rc))
            }
        }
        // Настоящая пара EN/RU отличается минимум на 33 буквах.
        guard pairs.count >= 33 else { return }
        keyMapPair = pair
        KeyTable.install(pairs)
    }

    // MARK: - Внутреннее

    private static func id(of src: TISInputSource) -> String? {
        guard let key = kTISPropertyInputSourceID,
              let raw = TISGetInputSourceProperty(src, key) else { return nil }
        return Unmanaged<CFString>.fromOpaque(raw).takeUnretainedValue() as String
    }

    private func enabledLayouts() -> [(id: String, src: TISInputSource)] {
        guard let typeKey = kTISPropertyInputSourceType,
              let layoutType = kTISTypeKeyboardLayout else { return [] }
        let filter = [typeKey: layoutType] as CFDictionary
        guard let list = TISCreateInputSourceList(filter, false)?.takeRetainedValue()
                as? [TISInputSource] else { return [] }
        return list.compactMap { src in
            guard let id = Self.id(of: src) else { return nil }
            return (id, src)
        }
    }

    private func source(for layout: Layout) -> TISInputSource? {
        let candidates = enabledLayouts().filter { Self.classify($0.id) == layout }
        if let preferred = lastUsedID[layout],
           let hit = candidates.first(where: { $0.id == preferred }) {
            return hit.src
        }
        for id in Self.canonical[layout] ?? [] {
            if let hit = candidates.first(where: { $0.id == id }) { return hit.src }
        }
        return candidates.first?.src
    }

    private static func translate(_ keyCode: CGKeyCode, shift: Bool, capsLock: Bool,
                                  source: TISInputSource) -> String? {
        guard let dataKey = kTISPropertyUnicodeKeyLayoutData,
              let raw = TISGetInputSourceProperty(source, dataKey) else { return nil }
        let data = Unmanaged<CFData>.fromOpaque(raw).takeUnretainedValue()
        guard let bytes = CFDataGetBytePtr(data) else { return nil }
        let layoutPtr = UnsafeRawPointer(bytes).assumingMemoryBound(to: UCKeyboardLayout.self)

        var modifiers: UInt32 = 0
        if shift { modifiers |= UInt32((shiftKey >> 8) & 0xFF) }
        if capsLock { modifiers |= UInt32((alphaLock >> 8) & 0xFF) }

        var deadKeyState: UInt32 = 0
        var length = 0
        var chars = [UniChar](repeating: 0, count: 4)
        let status = UCKeyTranslate(layoutPtr, UInt16(keyCode), UInt16(kUCKeyActionDown),
                                    modifiers, UInt32(LMGetKbdType()),
                                    OptionBits(kUCKeyTranslateNoDeadKeysBit),
                                    &deadKeyState, chars.count, &length, &chars)
        guard status == noErr, length > 0 else { return nil }
        return String(utf16CodeUnits: chars, count: length)
    }
}
