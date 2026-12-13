//
//  AppDelegate.swift — значок в строке меню, меню, разрешения.
//

import AppKit
import ApplicationServices
import IOKit.hid
import ServiceManagement

final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    private let typist = Typist()
    private lazy var engine = Engine(typist: typist)
    private var statusItem: NSStatusItem!
    private var permissionTimer: Timer?
    private var flashWork: DispatchWorkItem?
    private lazy var onboarding = Onboarding(
        openAccessibility: { [weak self] in self?.openAccessibility() },
        openInputMonitoring: { [weak self] in self?.openInputMonitoring() })

    static let appName = "Ебаный переключатель клавиатуры"

    // MARK: - Запуск

    func applicationDidFinishLaunching(_ note: Notification) {
        Settings.register()

        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        let menu = NSMenu()
        menu.delegate = self
        statusItem.menu = menu

        Settings.frontmostBundleID = NSWorkspace.shared.frontmostApplication?.bundleIdentifier
        NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main
        ) { note in
            let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
            Settings.frontmostBundleID = app?.bundleIdentifier
        }

        DistributedNotificationCenter.default().addObserver(
            self, selector: #selector(layoutChanged),
            name: NSNotification.Name("com.apple.Carbon.TISNotifySelectedKeyboardInputSourceChanged"),
            object: nil)
        // Подстраховка: уведомление о смене раскладки иногда теряется.
        let reconcile = Timer(timeInterval: 2, repeats: true) { [weak self] _ in self?.refreshLayout() }
        RunLoop.main.add(reconcile, forMode: .common)

        typist.onCorrected = { [weak self] in self?.flash() }

        refreshLayout()
        startEngine()
    }

    @objc private func layoutChanged() {
        for delay in [0.0, 0.15, 0.5] {
            DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in self?.refreshLayout() }
        }
    }

    private func refreshLayout() {
        Layouts.shared.refreshKeyMap()
        updateTitle()
    }

    // MARK: - Разрешения

    private var hasAccessibility: Bool { AXIsProcessTrusted() }
    private var hasInputMonitoring: Bool {
        IOHIDCheckAccess(kIOHIDRequestTypeListenEvent) == kIOHIDAccessTypeGranted
    }

    private func startEngine() {
        if hasAccessibility && hasInputMonitoring && engine.start() {
            updateTitle()
            return
        }
        // Окно с двумя кнопками; системные запросы — по нажатию кнопок,
        // чтобы человек сначала увидел объяснение.
        onboarding.show(ax: hasAccessibility, input: hasInputMonitoring)
        // Ждём, пока пользователь включит доступ в Системных настройках.
        // После выдачи перезапускаемся: свежий процесс гарантированно
        // получает события от перехватчика.
        permissionTimer?.invalidate()
        permissionTimer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] t in
            guard let self else { return }
            let ax = self.hasAccessibility, input = self.hasInputMonitoring
            self.onboarding.update(ax: ax, input: input)
            guard ax, input else { return }
            t.invalidate()
            self.onboarding.close()
            self.relaunch()
        }
        updateTitle()
    }

    private func requestPermissions() {
        if !hasAccessibility {
            let options = ["AXTrustedCheckOptionPrompt": true] as CFDictionary
            _ = AXIsProcessTrustedWithOptions(options)
        }
        if !hasInputMonitoring {
            _ = IOHIDRequestAccess(kIOHIDRequestTypeListenEvent)
        }
    }

    @objc private func openAccessibility() {
        requestPermissions()
        NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility")!)
    }

    @objc private func openInputMonitoring() {
        requestPermissions()
        NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ListenEvent")!)
    }

    @objc private func showOnboarding() {
        onboarding.show(ax: hasAccessibility, input: hasInputMonitoring)
    }

    @objc private func relaunch() {
        let path = Bundle.main.bundlePath
        let task = Process()
        task.executableURL = URL(fileURLWithPath: "/bin/sh")
        task.arguments = ["-c", "sleep 0.7; /usr/bin/open -n \"$0\"", path]
        try? task.run()
        NSApp.terminate(nil)
    }

    // MARK: - Значок

    private func updateTitle() {
        guard let button = statusItem?.button else { return }
        let label = Layouts.shared.current()?.label ?? "··"
        let ready = engine.isRunning
        let text = ready ? label : label + " !"
        let dimmed = !Settings.autoCorrect || !ready
        button.attributedTitle = NSAttributedString(string: text, attributes: [
            .font: NSFont.monospacedSystemFont(ofSize: 12, weight: .semibold),
            .foregroundColor: dimmed ? NSColor.secondaryLabelColor : NSColor.labelColor,
            .baselineOffset: 0.5
        ])
        button.toolTip = ready ? Self.appName : "Нужен доступ — откройте меню"
    }

    /// Короткое подчёркивание значка после автоисправления.
    private func flash() {
        guard let button = statusItem?.button else { return }
        updateTitle()
        let t = NSMutableAttributedString(attributedString: button.attributedTitle)
        t.addAttribute(.underlineStyle, value: NSUnderlineStyle.thick.rawValue,
                       range: NSRange(location: 0, length: t.length))
        button.attributedTitle = t
        flashWork?.cancel()
        let work = DispatchWorkItem { [weak self] in self?.updateTitle() }
        flashWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.6, execute: work)
    }

    // MARK: - Меню

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()

        if !engine.isRunning {
            menu.addItem(item("Выдать разрешения…", #selector(showOnboarding)))
            menu.addItem(item("Перезапустить", #selector(relaunch)))
            menu.addItem(.separator())
        }

        menu.addItem(toggle("Исправлять раскладку", Settings.autoCorrect, #selector(toggleAutoCorrect)))
        menu.addItem(toggle("Исправлять и по Enter", Settings.correctOnEnter, #selector(toggleEnter)))

        if let app = NSWorkspace.shared.frontmostApplication, let id = app.bundleIdentifier,
           id != Bundle.main.bundleIdentifier {
            let name = app.localizedName ?? id
            let on = !Settings.ignoredApps.contains(id)
            let it = toggle("Работать в «\(name)»", on, #selector(toggleApp(_:)))
            it.representedObject = id
            menu.addItem(it)
        }

        menu.addItem(.separator())
        let current = Layouts.shared.current()
        menu.addItem(item("Переключить на \(current == .ru ? "EN" : "RU")", #selector(switchLayout)))
        menu.addItem(item("Слова-исключения…", #selector(editExceptions)))
        menu.addItem(.separator())
        menu.addItem(disabled("⌫ сразу после исправления — отменить"))
        menu.addItem(disabled("⌥ (тап) — перевести последнее слово"))
        menu.addItem(disabled("⌥⇧R — перевести выделенный текст"))
        menu.addItem(.separator())
        menu.addItem(toggle("Запускать при входе", SMAppService.mainApp.status == .enabled, #selector(toggleLogin)))
        let quit = item("Выйти", #selector(quit))
        quit.keyEquivalent = "q"
        menu.addItem(quit)
    }

    private func item(_ title: String, _ action: Selector) -> NSMenuItem {
        let it = NSMenuItem(title: title, action: action, keyEquivalent: "")
        it.target = self
        return it
    }

    private func toggle(_ title: String, _ on: Bool, _ action: Selector) -> NSMenuItem {
        let it = item(title, action)
        it.state = on ? .on : .off
        return it
    }

    private func disabled(_ title: String) -> NSMenuItem {
        let it = NSMenuItem(title: title, action: nil, keyEquivalent: "")
        it.isEnabled = false
        return it
    }

    // MARK: - Действия

    @objc private func toggleAutoCorrect() {
        Settings.autoCorrect.toggle()
        updateTitle()
    }

    @objc private func toggleEnter() { Settings.correctOnEnter.toggle() }

    @objc private func toggleApp(_ sender: NSMenuItem) {
        guard let id = sender.representedObject as? String else { return }
        Settings.setIgnored(id, !Settings.ignoredApps.contains(id))
    }

    @objc private func switchLayout() {
        let target: Layout = Layouts.shared.current() == .ru ? .en : .ru
        Layouts.shared.select(target)
        updateTitle()
    }

    @objc private func toggleLogin() {
        do {
            if SMAppService.mainApp.status == .enabled {
                try SMAppService.mainApp.unregister()
            } else {
                try SMAppService.mainApp.register()
            }
        } catch {
            alert("Не получилось изменить автозапуск", error.localizedDescription)
        }
    }

    @objc private func editExceptions() {
        let scroll = NSTextView.scrollableTextView()
        scroll.frame = NSRect(x: 0, y: 0, width: 320, height: 220)
        scroll.borderType = .bezelBorder
        let textView = scroll.documentView as! NSTextView
        textView.font = .monospacedSystemFont(ofSize: 13, weight: .regular)
        textView.string = Settings.exceptions.joined(separator: "\n")
        textView.isAutomaticSpellingCorrectionEnabled = false
        textView.isAutomaticTextReplacementEnabled = false

        let a = NSAlert()
        a.messageText = "Слова-исключения"
        a.informativeText = "Эти слова никогда не исправляются. По одному на строку. Слово, которое вы дважды отменили, попадает сюда само."
        a.accessoryView = scroll
        a.addButton(withTitle: "Сохранить")
        a.addButton(withTitle: "Отмена")
        NSApp.activate(ignoringOtherApps: true)
        a.window.initialFirstResponder = textView
        if a.runModal() == .alertFirstButtonReturn {
            Settings.exceptions = textView.string.components(separatedBy: .newlines)
        }
    }

    @objc private func quit() { NSApp.terminate(nil) }

    private func alert(_ title: String, _ text: String) {
        let a = NSAlert()
        a.messageText = title
        a.informativeText = text
        NSApp.activate(ignoringOtherApps: true)
        a.runModal()
    }
}
