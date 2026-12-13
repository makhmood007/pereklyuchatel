//
//  Settings.swift — настройки в UserDefaults и активное приложение.
//

import AppKit

enum Settings {
    private static let d = UserDefaults.standard

    private enum Key {
        static let autoCorrect = "autoCorrect"
        static let correctOnEnter = "correctOnEnter"
        static let ignoredApps = "ignoredApps"
        static let exceptions = "exceptions"
    }

    /// Редакторы кода и менеджеры паролей — там исправлять опасно.
    static let defaultIgnoredApps = [
        "com.apple.dt.Xcode",
        "com.microsoft.VSCode",
        "com.todesktop.230313mzl4w4u92",          // Cursor
        "com.jetbrains.intellij", "com.jetbrains.pycharm", "com.jetbrains.WebStorm",
        "com.google.android.studio",
        "com.sublimetext.4", "dev.zed.Zed",
        "com.1password.1password", "com.agilebits.onepassword7",
        "com.bitwarden.desktop", "com.apple.keychainaccess", "com.apple.Passwords"
    ]

    static func register() {
        d.register(defaults: [
            Key.autoCorrect: true,
            Key.correctOnEnter: false,
            Key.ignoredApps: defaultIgnoredApps,
            Key.exceptions: [String]()
        ])
        reloadIgnored()
    }

    static var autoCorrect: Bool {
        get { d.bool(forKey: Key.autoCorrect) }
        set { d.set(newValue, forKey: Key.autoCorrect) }
    }

    static var correctOnEnter: Bool {
        get { d.bool(forKey: Key.correctOnEnter) }
        set { d.set(newValue, forKey: Key.correctOnEnter) }
    }

    // MARK: - Слова-исключения

    static var exceptions: [String] {
        get { d.stringArray(forKey: Key.exceptions) ?? [] }
        set {
            var seen = Set<String>()
            let clean = newValue
                .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                .filter { !$0.isEmpty && seen.insert($0.lowercased()).inserted }
            d.set(clean, forKey: Key.exceptions)
            exceptionSet = Set(clean.map { $0.lowercased() })
        }
    }

    private static var exceptionSet: Set<String> =
        Set((UserDefaults.standard.stringArray(forKey: Key.exceptions) ?? []).map { $0.lowercased() })

    static func isException(_ word: String) -> Bool {
        exceptionSet.contains(word.lowercased())
    }

    static func addException(_ word: String) {
        guard !isException(word) else { return }
        exceptions = exceptions + [word]
    }

    // MARK: - Приложения

    /// Bundle id активного приложения; обновляет AppDelegate (главный поток).
    static var frontmostBundleID: String?
    private static var ignoredSet = Set<String>()

    static var ignoredApps: [String] {
        get { d.stringArray(forKey: Key.ignoredApps) ?? defaultIgnoredApps }
        set { d.set(newValue, forKey: Key.ignoredApps); reloadIgnored() }
    }

    private static func reloadIgnored() { ignoredSet = Set(ignoredApps) }

    static var isFrontmostIgnored: Bool {
        guard let id = frontmostBundleID else { return false }
        return ignoredSet.contains(id)
    }

    static func setIgnored(_ bundleID: String, _ ignored: Bool) {
        var list = ignoredApps.filter { $0 != bundleID }
        if ignored { list.append(bundleID) }
        ignoredApps = list
    }
}
