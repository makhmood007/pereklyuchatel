//
//  Selection.swift — ⌥⇧R: перепечатать выделенный текст в другой раскладке.
//  Через буфер обмена: ⌘C → конвертация → ⌘V, прежний буфер восстанавливается.
//

import AppKit
import Carbon.HIToolbox

enum Selection {
    private static let lock = NSLock()
    private static var busy = false

    static func convert(using typist: Typist) {
        let start: Bool = lock.locked {
            if busy { return false }
            busy = true
            return true
        }
        guard start else { return }

        DispatchQueue.global(qos: .userInitiated).async {
            defer { lock.locked { busy = false } }
            let pb = NSPasteboard.general
            let saved = snapshot(pb)
            let before = pb.changeCount

            waitForModifiersReleased()
            typist.press(CGKeyCode(kVK_ANSI_C), flags: .maskCommand)

            var waited = 0.0
            while pb.changeCount == before && waited < 0.6 {
                Thread.sleep(forTimeInterval: 0.05)
                waited += 0.05
            }
            guard pb.changeCount != before else { return }   // ничего не выделено

            guard let text = pb.string(forType: .string), !text.isEmpty,
                  let from = dominantLayout(text) else {
                restore(pb, saved)
                return
            }
            pb.clearContents()
            pb.setString(KeyTable.convert(text, from: from), forType: .string)
            typist.press(CGKeyCode(kVK_ANSI_V), flags: .maskCommand)
            Thread.sleep(forTimeInterval: 0.25)
            Layouts.shared.select(from.other)
            Thread.sleep(forTimeInterval: 0.15)
            restore(pb, saved)
        }
    }

    private static func dominantLayout(_ text: String) -> Layout? {
        var lat = 0, cyr = 0
        for s in text.unicodeScalars {
            if Script.isLatin(s) { lat += 1 } else if Script.isCyrillic(s) { cyr += 1 }
        }
        if lat == 0 && cyr == 0 { return nil }
        return lat >= cyr ? .en : .ru
    }

    private static func waitForModifiersReleased() {
        var waited = 0.0
        while waited < 1.0 {
            let f = CGEventSource.flagsState(.combinedSessionState)
            if !f.contains(.maskAlternate) && !f.contains(.maskShift)
                && !f.contains(.maskCommand) && !f.contains(.maskControl) { return }
            Thread.sleep(forTimeInterval: 0.02)
            waited += 0.02
        }
    }

    private static func snapshot(_ pb: NSPasteboard) -> [NSPasteboardItem] {
        (pb.pasteboardItems ?? []).map { item in
            let copy = NSPasteboardItem()
            for type in item.types {
                if let data = item.data(forType: type) { copy.setData(data, forType: type) }
            }
            return copy
        }
    }

    private static func restore(_ pb: NSPasteboard, _ items: [NSPasteboardItem]) {
        pb.clearContents()
        if !items.isEmpty { pb.writeObjects(items) }
    }
}
