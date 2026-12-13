import AppKit

Layouts.shared.refreshKeyMap()
print("Словари надёжны:", Spell.isReliable)

let shouldFix: [(String, Layout, String)] = [
    ("ghbdtn", .en, "привет"), ("rfr", .en, "как"), ("ltkf", .en, "дела"),
    ("pf", .en, "за"), ("yt", .en, "не"), ("f", .en, "а"), ("z", .en, "я"),
    (";bpym", .en, "жизнь"), (",sk", .en, "был"), ("Ghbdtn", .en, "Привет"),
    ("'nj", .en, "это"), ("vfvf", .en, "мама"), ("cgfcb,j", .en, "спасибо"),
    ("ctujlyz", .en, "сегодня"), ("hf,jnf", .en, "работа"), ("nfr", .en, "так"),
    ("lf", .en, "да"), ("ytn", .en, "нет"), ("jy", .en, "он"),
    ("руддщ", .ru, "hello"), ("ьщерук", .ru, "mother"), ("ырщц", .ru, "show"),
    ("цщкл", .ru, "work"), ("еру", .ru, "the"), ("фтв", .ru, "and"), ("шы", .ru, "is"),
]
let shouldKeep: [(String, Layout)] = [
    ("hello", .en), ("the", .en), ("a", .en), ("I", .en), ("i", .en), ("http", .en),
    ("https", .en), ("git", .en), ("ls", .en), ("npm", .en), ("ssh", .en), ("cd", .en),
    ("rm", .en), ("Safia", .en), ("salom", .en), ("rahmat", .en), ("yaxshi", .en),
    ("GoDrink", .en), ("ok", .en), ("is", .en), ("it", .en), ("to", .en), ("in", .en),
    ("on", .en), ("do", .en), ("go", .en), ("no", .en), ("my", .en), ("we", .en),
    ("API", .en), ("iOS", .en), ("macOS", .en), ("json", .en), ("str", .en), ("btn", .en),
    ("привет", .ru), ("как", .ru), ("дела", .ru), ("я", .ru), ("в", .ru), ("мы", .ru),
    ("не", .ru), ("да", .ru), ("ок", .ru), ("нет", .ru), ("Ташкент", .ru), ("щас", .ru),
    ("норм", .ru), ("спс", .ru), ("пж", .ru), ("кста", .ru),
]

var fails = 0
for (w, l, exp) in shouldFix {
    let got = Detector.analyze(w, typedIn: l)
    if got != exp { fails += 1; print("✗ исправить \(w) → ждали \(exp), получили \(got ?? "nil")") }
}
for (w, l) in shouldKeep {
    if let got = Detector.analyze(w, typedIn: l) { fails += 1; print("✗ не трогать \(w), а получили \(got)") }
}
print("Итого: \(shouldFix.count + shouldKeep.count - fails)/\(shouldFix.count + shouldKeep.count) ок")
exit(fails == 0 ? 0 : 1)
