//
//  Engine.swift — перехват клавиатуры (CGEventTap) и логика слов.
//
//  Копим набираемое слово. На границе слова (пробел, знак) спрашиваем
//  Detector; если раскладка была не та — съедаем граничную клавишу и
//  отдаём Typist: стереть, переключить, перепечатать слово и границу.
//
//  ⌫ сразу после исправления — откат. Короткий тап ⌥ — откат или
//  ручная конвертация текущего/последнего слова. ⌥⇧R — выделенный текст.
//
//  Всё состояние живёт на главном потоке: туда подключён перехватчик.
//

import AppKit
import Carbon
import os

private let log = Logger(subsystem: "com.makhmood.switcher", category: "engine")

final class Engine {
    private let typist: Typist
    private var tap: CFMachPort?
    private var runLoopSource: CFRunLoopSource?

    // Состояние набора
    private var buffer = ""
    /// Последнее законченное слово и всё, что набрано после него до каретки.
    private var lastWord: (word: String, tail: String, at: Date)?
    /// Слово только что сконвертировано вручную — не исправлять его обратно.
    private var manualPending = false
    /// Было ли реальное нажатие после последнего исправления.
    private var typedSinceCorrection = true

    // Тап ⌥
    private var optionDown = false
    private var optionCandidate = false
    private var optionDownAt = Date.distantPast

    // Нажатия, придержанные во время исправления
    private var queued: [(CGKeyCode, CGEventFlags)] = []

    // Откаты: слово не трогаем минуту, после двух откатов — в исключения
    private var revertedUntil: [String: Date] = [:]
    private var revertCounts: [String: Int] = [:]

    private static let caretKeys: Set<Int> = [
        kVK_Escape, kVK_Tab, kVK_ForwardDelete,
        kVK_LeftArrow, kVK_RightArrow, kVK_UpArrow, kVK_DownArrow,
        kVK_Home, kVK_End, kVK_PageUp, kVK_PageDown, kVK_Help
    ]

    var isRunning: Bool { tap != nil }
    private(set) var sawFirstKey = false

    init(typist: Typist) {
        self.typist = typist
        typist.drain = { [weak self] target in self?.drainQueued(for: target) ?? [] }
    }

    // MARK: - Запуск

    @discardableResult
    func start() -> Bool {
        guard tap == nil else { return true }
        let mask: CGEventMask =
              (1 << CGEventType.keyDown.rawValue)
            | (1 << CGEventType.flagsChanged.rawValue)
            | (1 << CGEventType.leftMouseDown.rawValue)
            | (1 << CGEventType.rightMouseDown.rawValue)
            | (1 << CGEventType.otherMouseDown.rawValue)

        guard let tap = CGEvent.tapCreate(
            tap: .cgSessionEventTap, place: .headInsertEventTap, options: .defaultTap,
            eventsOfInterest: mask, callback: Engine.callback,
            userInfo: Unmanaged.passUnretained(self).toOpaque()
        ) else {
            log.error("tapCreate failed — no Accessibility access")
            return false
        }
        guard let src = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, tap, 0) else {
            CGEvent.tapEnable(tap: tap, enable: false)
            return false
        }
        self.tap = tap
        self.runLoopSource = src
        // Главный runloop — самый надёжный вариант на macOS 14+.
        CFRunLoopAddSource(CFRunLoopGetMain(), src, .commonModes)
        CGEvent.tapEnable(tap: tap, enable: true)
        log.info("event tap started")
        return true
    }

    // MARK: - Обработка событий

    private static let callback: CGEventTapCallBack = { _, type, event, info in
        guard let info else { return Unmanaged.passUnretained(event) }
        return Unmanaged<Engine>.fromOpaque(info).takeUnretainedValue().handle(type, event)
    }

    private func handle(_ type: CGEventType, _ event: CGEvent) -> Unmanaged<CGEvent>? {
        let pass = Unmanaged.passUnretained(event)

        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            if let tap { CGEvent.tapEnable(tap: tap, enable: true) }
            return pass
        }
        if type == .keyDown && !sawFirstKey {
            sawFirstKey = true
            log.info("first key delivered — engine is live")
        }

        let tag = event.getIntegerValueField(.eventSourceUserData)
        if tag == Typist.syntheticTag { return pass }
        if tag == Typist.replayTag {
            if type == .keyDown { trackReplayed(event) }
            return pass
        }

        let optionWasDown = optionDown
        if type == .flagsChanged { optionDown = event.flags.contains(.maskAlternate) }

        // Пароли, sudo, экран блокировки — не трогаем вообще.
        if Bool(IsSecureEventInputEnabled()) || Settings.isFrontmostIgnored {
            resetAll()
            return pass
        }

        // Пока исправляем — придерживаем нажатия, иначе они перемешаются
        // с нашими ⌫. Typist допечатает их сразу после.
        if typist.isBusy {
            optionCandidate = false
            if type == .keyDown && queued.count < 64 {
                queued.append((CGKeyCode(event.getIntegerValueField(.keyboardEventKeycode)), event.flags))
                return nil
            }
            return pass
        }

        switch type {
        case .leftMouseDown, .rightMouseDown, .otherMouseDown:
            resetAll()
            typedSinceCorrection = true
            return pass
        case .flagsChanged:
            flagsChanged(event.flags, optionWasDown: optionWasDown)
            return pass
        case .keyDown:
            return keyDown(event)
        default:
            return pass
        }
    }

    private func keyDown(_ event: CGEvent) -> Unmanaged<CGEvent>? {
        let pass = Unmanaged.passUnretained(event)
        let code = Int(event.getIntegerValueField(.keyboardEventKeycode))
        let flags = event.flags
        let cmd = flags.contains(.maskCommand), ctrl = flags.contains(.maskControl)
        let alt = flags.contains(.maskAlternate), shift = flags.contains(.maskShift)

        optionCandidate = false
        let hadTyped = typedSinceCorrection
        typedSinceCorrection = true

        // ⌥⇧R — выделенный текст в другую раскладку.
        if code == kVK_ANSI_R && alt && shift && !cmd && !ctrl {
            resetAll()
            Selection.convert(using: typist)
            return nil
        }

        // Сочетания клавиш — не текст.
        if cmd || ctrl || alt {
            resetAll()
            return pass
        }

        if code == kVK_Return || code == kVK_ANSI_KeypadEnter {
            let word = buffer
            let skip = manualPending
            resetAll()
            if Settings.correctOnEnter, !skip, !word.isEmpty,
               autoCorrect(word, tail: "", thenKey: (CGKeyCode(code), flags)) {
                return nil
            }
            return pass
        }

        if Self.caretKeys.contains(code) {
            resetAll()
            return pass
        }

        if code == kVK_Delete {
            // ⌫ сразу после автоисправления — вернуть как было.
            if !hadTyped, let last = typist.last, !last.manual,
               Date().timeIntervalSince(last.at) < 5, revert(last) {
                return nil
            }
            noteBackspace()
            return pass
        }

        guard let typed = text(of: event), !typed.isEmpty else { return pass }
        if isFunctionKey(typed) {
            resetAll()
            return pass
        }

        if isBoundary(typed) {
            let word = buffer
            if !word.isEmpty, !manualPending, autoCorrect(word, tail: typed) {
                buffer = ""
                manualPending = false
                lastWord = nil
                return nil   // граничную клавишу напечатает Typist
            }
            closeWord(with: typed)
            return pass
        }

        append(typed)
        return pass
    }

    // MARK: - Автоисправление

    private func autoCorrect(_ word: String, tail: String,
                             thenKey: (CGKeyCode, CGEventFlags)? = nil) -> Bool {
        guard Settings.autoCorrect else { return false }
        if Settings.isException(word) { return false }
        if let until = revertedUntil[word.lowercased()], until > Date() { return false }
        if CGEventSource.flagsState(.combinedSessionState).contains(.maskAlphaShift) { return false }

        // Раскладку берём по буквам слова, а не у системы: после нашего
        // переключения система может ещё не успеть его применить.
        guard let layout = Script.layout(of: word) ?? Layouts.shared.current(),
              let fixed = Detector.analyze(word, typedIn: layout) else { return false }

        let fixedTail = KeyTable.convert(tail, from: layout)
        let record = Typist.Correction(typed: word, typedTail: tail, inserted: fixed + fixedTail,
                                       from: layout, to: layout.other, at: Date(), manual: false)
        // После Enter каретка уже на новой строке — откат был бы опасен.
        guard typist.replace(deleting: word.count, with: fixed + fixedTail, switchTo: layout.other,
                             record: thenKey == nil ? record : nil, thenKey: thenKey) else { return false }
        typedSinceCorrection = false
        log.info("auto-corrected \(layout.rawValue, privacy: .public) → \(layout.other.rawValue, privacy: .public)")
        return true
    }

    @discardableResult
    private func revert(_ c: Typist.Correction) -> Bool {
        guard typist.revert() else { return false }
        let key = c.typed.lowercased()
        revertedUntil[key] = Date().addingTimeInterval(60)
        revertCounts[key, default: 0] += 1
        if revertCounts[key, default: 0] >= 2 {
            Settings.addException(c.typed)
            log.info("word added to exceptions after 2 reverts")
        }
        resetAll()
        if c.typedTail.isEmpty {
            buffer = c.typed
        } else {
            lastWord = (c.typed, c.typedTail, Date())
        }
        return true
    }

    // MARK: - Тап ⌥

    private func flagsChanged(_ f: CGEventFlags, optionWasDown: Bool) {
        let alt = f.contains(.maskAlternate)
        let others = f.contains(.maskCommand) || f.contains(.maskControl) || f.contains(.maskShift)
        if alt {
            if others {
                optionCandidate = false
            } else if !optionWasDown {
                optionCandidate = true
                optionDownAt = Date()
            }
        } else if optionWasDown {
            if optionCandidate && Date().timeIntervalSince(optionDownAt) < 0.5 { optionTap() }
            optionCandidate = false
        }
    }

    /// 1) откат свежего автоисправления; 2) конвертация набираемого слова;
    /// 3) конвертация последнего слова (повторный тап — обратно).
    private func optionTap() {
        if let last = typist.last, !last.manual, !typedSinceCorrection,
           Date().timeIntervalSince(last.at) < 30 {
            revert(last)
            return
        }
        if !buffer.isEmpty {
            if let (word, _) = convertManually(buffer, tail: "") {
                buffer = word
                manualPending = true
                lastWord = nil
            }
            return
        }
        if let w = lastWord, Date().timeIntervalSince(w.at) < 30,
           let (word, tail) = convertManually(w.word, tail: w.tail) {
            lastWord = (word, tail, Date())
        }
    }

    private func convertManually(_ word: String, tail: String) -> (String, String)? {
        guard let layout = Script.layout(of: word) ?? Layouts.shared.current() else { return nil }
        let w = KeyTable.convert(word, from: layout)
        let t = KeyTable.convert(tail, from: layout)
        let record = Typist.Correction(typed: word, typedTail: tail, inserted: w + t,
                                       from: layout, to: layout.other, at: Date(), manual: true)
        guard typist.replace(deleting: (word + tail).count, with: w + t,
                             switchTo: layout.other, record: record) else { return nil }
        typedSinceCorrection = false
        return (w, t)
    }

    // MARK: - Придержанные нажатия

    /// Текстовые клавиши отрисовываем сами по таблице целевой раскладки:
    /// система может ещё не применить переключение.
    private func drainQueued(for target: Layout) -> [Typist.Replay] {
        let keys = queued
        queued.removeAll()
        return keys.map { code, flags in
            if !flags.contains(.maskCommand), !flags.contains(.maskControl),
               !flags.contains(.maskAlternate), Layouts.isTextKey(code),
               let s = Layouts.shared.character(keyCode: code, shift: flags.contains(.maskShift),
                                                capsLock: flags.contains(.maskAlphaShift), in: target),
               !s.isEmpty {
                return .text(s)
            }
            return .key(code, flags)
        }
    }

    /// Допечатанное нажатие: обновляем состояние, но ничего не исправляем.
    private func trackReplayed(_ event: CGEvent) {
        typedSinceCorrection = true
        optionCandidate = false
        let f = event.flags
        if f.contains(.maskCommand) || f.contains(.maskControl) || f.contains(.maskAlternate) {
            resetAll(); return
        }
        let code = Int(event.getIntegerValueField(.keyboardEventKeycode))
        if code == kVK_Delete { noteBackspace(); return }
        if code == kVK_Return || code == kVK_ANSI_KeypadEnter || Self.caretKeys.contains(code) {
            resetAll(); return
        }
        guard let typed = text(of: event), !typed.isEmpty else { return }
        if isFunctionKey(typed) { resetAll() }
        else if isBoundary(typed) { closeWord(with: typed) }
        else { append(typed) }
    }

    // MARK: - Буфер

    private func resetAll() {
        buffer = ""
        lastWord = nil
        manualPending = false
        optionCandidate = false
    }

    private func append(_ s: String) {
        buffer += s
        if buffer.count > 48 { buffer.removeFirst(buffer.count - 48) }
    }

    private func closeWord(with typed: String) {
        if !buffer.isEmpty {
            lastWord = (buffer, typed, Date())
            buffer = ""
            manualPending = false
        } else if var w = lastWord {
            w.tail += typed
            w.at = Date()
            lastWord = w
        }
    }

    /// ⌫ без отката: повторяем его в своём состоянии. Стёрли границу
    /// целиком — слово снова «открыто» и продолжается в буфере.
    private func noteBackspace() {
        if !buffer.isEmpty {
            buffer.removeLast()
            if buffer.isEmpty { manualPending = false }
            return
        }
        guard var w = lastWord else { return }
        if !w.tail.isEmpty { w.tail.removeLast() }
        if w.tail.isEmpty {
            buffer = w.word
            lastWord = nil
        } else {
            lastWord = w
        }
    }

    // MARK: - Вспомогательное

    private func text(of event: CGEvent) -> String? {
        var length = 0
        var chars = [UniChar](repeating: 0, count: 8)
        event.keyboardGetUnicodeString(maxStringLength: chars.count, actualStringLength: &length,
                                       unicodeString: &chars)
        return length > 0 ? String(utf16CodeUnits: chars, count: length) : nil
    }

    /// F-клавиши и стрелки с Fn отдают символы из private use area.
    private func isFunctionKey(_ s: String) -> Bool {
        guard let first = s.unicodeScalars.first else { return false }
        return (0xF700...0xF8FF).contains(first.value) || first.value < 0x20
    }

    private func isBoundary(_ s: String) -> Bool {
        s.allSatisfy { ch in
            !ch.isLetter && !ch.isNumber && ch != "-" && ch != "'"
                && !KeyTable.isRussianLetterKey(ch)
        }
    }
}
