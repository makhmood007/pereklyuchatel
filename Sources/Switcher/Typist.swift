//
//  Typist.swift — стирает неправильный текст, переключает раскладку и
//  печатает правильный. Работает на своей очереди, чтобы не тормозить ввод.
//
//  Клавиши, нажатые пока идёт исправление, Engine придерживает; после
//  исправления они допечатываются по порядку уже в новой раскладке.
//

import AppKit
import Carbon.HIToolbox

final class Typist {
    /// Метка наших собственных событий — перехватчик их пропускает.
    static let syntheticTag: Int64 = 0x5317_C0DE
    /// Метка придержанных и заново отправленных нажатий пользователя.
    static let replayTag: Int64 = 0x5317_C0DF

    struct Correction {
        let typed: String       // что набрал пользователь
        let typedTail: String   // граница после слова (пробел, знак), как набрана
        let inserted: String    // что мы напечатали вместо этого
        let from: Layout
        let to: Layout
        let at: Date
        let manual: Bool        // ручная конвертация по ⌥
    }

    enum Replay {
        case text(String)
        case key(CGKeyCode, CGEventFlags)
    }

    /// Ставит Engine: отдаёт (и очищает) придержанные нажатия, отрисованные
    /// для раскладки. Вызывается на главном потоке.
    var drain: ((Layout) -> [Replay])?
    /// Вызывается на главном потоке после каждого автоисправления.
    var onCorrected: (() -> Void)?

    private let lock = NSLock()
    private var _busy = false
    private var _last: Correction?
    private let queue = DispatchQueue(label: "switcher.typist", qos: .userInteractive)

    var isBusy: Bool { lock.locked { _busy } }
    var last: Correction? { lock.locked { _last } }

    /// Стереть `count` символов, переключиться на `target`, напечатать `text`,
    /// затем, если надо, нажать `thenKey` (Enter). false — если уже занят.
    @discardableResult
    func replace(deleting count: Int, with text: String, switchTo target: Layout,
                 record: Correction?, thenKey: (CGKeyCode, CGEventFlags)? = nil) -> Bool {
        let started: Bool = lock.locked {
            if _busy { return false }
            _busy = true
            return true
        }
        guard started else { return false }

        queue.async {
            for _ in 0..<count {
                self.press(CGKeyCode(kVK_Delete), flags: [])
                Thread.sleep(forTimeInterval: 0.004)
            }
            Thread.sleep(forTimeInterval: 0.015)
            Layouts.shared.select(target)
            Thread.sleep(forTimeInterval: 0.02)
            for ch in text {
                self.type(String(ch))
                Thread.sleep(forTimeInterval: 0.003)
            }
            if let key = thenKey {
                Thread.sleep(forTimeInterval: 0.01)
                self.press(key.0, flags: key.1)
            }
            self.lock.locked { self._last = record }
            if let record, !record.manual {
                DispatchQueue.main.async { self.onCorrected?() }
            }
            self.replayAndFinish(target)
        }
        return true
    }

    /// Откатить последнее исправление: вернуть ровно то, что было набрано.
    @discardableResult
    func revert() -> Bool {
        guard let c = last else { return false }
        return replace(deleting: c.inserted.count, with: c.typed + c.typedTail,
                       switchTo: c.from, record: nil)
    }

    // MARK: - Допечатка придержанных клавиш

    /// Забираем придержанные нажатия на главном потоке (там же работает
    /// перехватчик), и если их нет — в том же блоке снимаем флаг занятости,
    /// чтобы ни одно нажатие не проскочило между проверкой и снятием флага.
    private func replayAndFinish(_ target: Layout) {
        for round in 1...20 {
            let lastRound = round == 20
            var items: [Replay] = []
            DispatchQueue.main.sync {
                items = self.drain?(target) ?? []
                if items.isEmpty || lastRound {
                    self.lock.locked { self._busy = false }
                }
            }
            for item in items {
                switch item {
                case .text(let s): type(s, tag: Self.replayTag)
                case .key(let code, let flags): press(code, flags: flags, tag: Self.replayTag)
                }
                Thread.sleep(forTimeInterval: 0.003)
            }
            if items.isEmpty || lastRound { return }
            Thread.sleep(forTimeInterval: 0.01)
        }
    }

    // MARK: - Синтез событий

    func press(_ code: CGKeyCode, flags: CGEventFlags, tag: Int64 = Typist.syntheticTag) {
        guard let src = CGEventSource(stateID: .combinedSessionState) else { return }
        for down in [true, false] {
            guard let e = CGEvent(keyboardEventSource: src, virtualKey: code, keyDown: down) else { continue }
            e.flags = flags
            e.setIntegerValueField(.eventSourceUserData, value: tag)
            e.post(tap: .cghidEventTap)
        }
    }

    private func type(_ s: String, tag: Int64 = Typist.syntheticTag) {
        guard let src = CGEventSource(stateID: .combinedSessionState) else { return }
        let utf16 = Array(s.utf16)
        for down in [true, false] {
            guard let e = CGEvent(keyboardEventSource: src, virtualKey: 0, keyDown: down) else { continue }
            e.setIntegerValueField(.eventSourceUserData, value: tag)
            // Буфер должен жить до post(): иначе указатель повиснет.
            utf16.withUnsafeBufferPointer { buf in
                e.keyboardSetUnicodeString(stringLength: buf.count, unicodeString: buf.baseAddress)
                e.post(tap: .cghidEventTap)
            }
        }
    }
}
