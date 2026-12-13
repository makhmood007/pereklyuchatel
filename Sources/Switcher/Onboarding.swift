//
//  Onboarding.swift — окно первого запуска: два разрешения с кнопками.
//  Статусы обновляет AppDelegate раз в секунду через update(ax:input:).
//

import AppKit

final class Onboarding: NSObject, NSWindowDelegate {
    private var window: NSWindow?
    private var axMark: NSTextField?
    private var inputMark: NSTextField?
    private let openAX: () -> Void
    private let openInput: () -> Void

    init(openAccessibility: @escaping () -> Void, openInputMonitoring: @escaping () -> Void) {
        self.openAX = openAccessibility
        self.openInput = openInputMonitoring
    }

    var isShown: Bool { window?.isVisible == true }

    func show(ax: Bool, input: Bool) {
        if window == nil { build() }
        update(ax: ax, input: input)
        NSApp.activate(ignoringOtherApps: true)
        window?.center()
        window?.makeKeyAndOrderFront(nil)
    }

    func close() { window?.close() }

    func update(ax: Bool, input: Bool) {
        set(axMark, ax)
        set(inputMark, input)
    }

    private func set(_ mark: NSTextField?, _ on: Bool) {
        mark?.stringValue = on ? "Включено" : "Не включено"
        mark?.textColor = on ? .systemGreen : .secondaryLabelColor
    }

    // MARK: - Вёрстка

    private func build() {
        let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 460, height: 10),
                         styleMask: [.titled, .closable], backing: .buffered, defer: false)
        w.title = AppDelegate.appName
        w.isReleasedWhenClosed = false
        w.delegate = self

        let title = label("Два разрешения — и всё заработает", size: 20, weight: .semibold)
        let text = label("macOS спрашивает их у любой программы, которая следит за раскладкой. "
                         + "Нажатия никуда не сохраняются и не отправляются.", size: 13)
        text.textColor = .secondaryLabelColor

        let (row1, m1) = row(name: "Универсальный доступ",
                             hint: "Чтобы стереть неправильное слово и напечатать правильное",
                             action: #selector(tapAX))
        let (row2, m2) = row(name: "Мониторинг ввода",
                             hint: "Чтобы видеть, какое слово вы набираете",
                             action: #selector(tapInput))
        axMark = m1
        inputMark = m2

        let foot = label("В настройках включите переключатель напротив «\(AppDelegate.appName)». "
                         + "Когда оба пункта включены, приложение перезапустится само и появится в строке меню как EN или RU.",
                         size: 12)
        foot.textColor = .secondaryLabelColor

        let stack = NSStackView(views: [title, text, row1, row2, foot])
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 14
        stack.setCustomSpacing(20, after: text)
        stack.setCustomSpacing(20, after: row2)
        stack.edgeInsets = NSEdgeInsets(top: 24, left: 24, bottom: 24, right: 24)
        stack.translatesAutoresizingMaskIntoConstraints = false

        let content = NSView()
        content.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: content.leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: content.trailingAnchor),
            stack.topAnchor.constraint(equalTo: content.topAnchor),
            stack.bottomAnchor.constraint(equalTo: content.bottomAnchor),
            stack.widthAnchor.constraint(equalToConstant: 460)
        ])
        for v in [text, foot, row1, row2] {
            v.widthAnchor.constraint(equalTo: stack.widthAnchor, constant: -48).isActive = true
        }
        w.contentView = content
        window = w
    }

    private func row(name: String, hint: String, action: Selector) -> (NSView, NSTextField) {
        let n = label(name, size: 14, weight: .semibold)
        let h = label(hint, size: 12)
        h.textColor = .secondaryLabelColor
        let mark = label("", size: 12, weight: .medium)
        let texts = NSStackView(views: [n, h, mark])
        texts.orientation = .vertical
        texts.alignment = .leading
        texts.spacing = 2

        let button = NSButton(title: "Открыть настройки", target: self, action: action)
        button.bezelStyle = .rounded
        button.setContentHuggingPriority(.required, for: .horizontal)
        button.setContentCompressionResistancePriority(.required, for: .horizontal)

        let row = NSStackView(views: [texts, button])
        row.orientation = .horizontal
        row.alignment = .centerY
        row.distribution = .fill
        row.spacing = 12
        texts.setContentHuggingPriority(.defaultLow, for: .horizontal)
        return (row, mark)
    }

    private func label(_ s: String, size: CGFloat, weight: NSFont.Weight = .regular) -> NSTextField {
        let l = NSTextField(wrappingLabelWithString: s)
        l.font = .systemFont(ofSize: size, weight: weight)
        l.isSelectable = false
        return l
    }

    @objc private func tapAX() { openAX() }
    @objc private func tapInput() { openInput() }
}
