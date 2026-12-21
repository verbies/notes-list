import UIKit

// Geometry measured from the iOS 26/27 system keyboard (dark), so the two feel the same under your thumbs.

enum Layer { case letters, numbers, symbols }

enum ShiftState { case off, on, locked }

enum KeyKind: Equatable {
    case char(String)
    case shift
    case delete
    case space
    case ret
    case layer(Layer)
    case emoji
    case clip
    case globe
}

struct KeyDef {
    var kind: KeyKind
    var frame: CGRect
    var row: Int
}

struct KBPalette {
    let key: UIColor
    let keyPressed: UIColor
    let popup: UIColor
    let text: UIColor
    let sub: UIColor
    let divider: UIColor
    let blue: UIColor
    let shadow: UIColor
    let panelChip: UIColor
    let dark: Bool

    static let dark = KBPalette(
        key: UIColor(white: 69 / 255, alpha: 1),
        keyPressed: UIColor(white: 112 / 255, alpha: 1),
        popup: UIColor(white: 82 / 255, alpha: 1),
        text: .white,
        sub: UIColor(white: 182 / 255, alpha: 1),
        divider: UIColor(red: 60 / 255, green: 60 / 255, blue: 62 / 255, alpha: 1),
        blue: UIColor(red: 10 / 255, green: 132 / 255, blue: 255 / 255, alpha: 1),
        shadow: .clear,
        panelChip: UIColor(white: 1, alpha: 0.1),
        dark: true)

    static let light = KBPalette(
        key: .white,
        keyPressed: UIColor(red: 172 / 255, green: 177 / 255, blue: 186 / 255, alpha: 1),
        popup: .white,
        text: .black,
        sub: UIColor(white: 0.35, alpha: 1),
        divider: UIColor(white: 0, alpha: 0.12),
        blue: UIColor(red: 0, green: 122 / 255, blue: 1, alpha: 1),
        shadow: UIColor(white: 0, alpha: 0.3),
        panelChip: UIColor(white: 0, alpha: 0.08),
        dark: false)
}

struct KBMetrics {
    let width: CGFloat
    let gap: CGFloat
    let kw: CGFloat
    var keyH: CGFloat
    var gapV: CGFloat
    let margin: CGFloat
    let radius: CGFloat = 8.5

    var pitch: CGFloat { kw + gap }
    var rowsHeight: CGFloat { 4 * keyH + 3 * gapV }
    static let barHeight: CGFloat = 44
    static let topWithBar: CGFloat = 49.3
    static let topNoBar: CGFloat = 10
    static let bottomPad: CGFloat = 4

    init(width: CGFloat) {
        self.width = width
        if width >= 700 {                      // iPad, iPhone Duo opened up
            gap = 7; keyH = 44; gapV = 9
            kw = min(80, (width - 28 - 9 * 7) / 10)
        } else if width >= 440 {               // iPhone Duo folded, Pro Max
            gap = 6.33; keyH = 44; gapV = 11.7
            kw = min(37, (width - 13.4 - 9 * 6.33) / 10)
        } else {
            gap = 6; keyH = 42.7; gapV = 11.3
            kw = min(37, (width - 13.4 - 9 * 6) / 10)
        }
        margin = (width - 10 * kw - 9 * gap) / 2
    }

    /// Shrinks key height and row gaps (never below 75%) so four rows fit in `avail` points
    func fitted(rows avail: CGFloat) -> KBMetrics {
        guard avail < rowsHeight else { return self }
        var m = self
        let f = max(0.75, avail / rowsHeight)
        m.keyH = (keyH * f).rounded(.down)
        m.gapV = max(4, ((avail - 4 * m.keyH) / 3).rounded(.down))
        return m
    }

    func height(bar: Bool) -> CGFloat {
        (bar ? Self.topWithBar : Self.topNoBar) + rowsHeight + Self.bottomPad
    }
}

enum KeyboardLayout {
    static let letters = ["qwertyuiop", "asdfghjkl", "zxcvbnm"].map { $0.map { String($0) } }
    static let numbers: [[String]] = [
        ["1", "2", "3", "4", "5", "6", "7", "8", "9", "0"],
        ["-", "/", ":", ";", "(", ")", "$", "&", "@", "\""],
        [".", ",", "?", "!", "'"]]
    static let symbols: [[String]] = [
        ["[", "]", "{", "}", "#", "%", "^", "*", "+", "="],
        ["_", "\\", "|", "~", "<", ">", "€", "£", "¥", "•"],
        [".", ",", "?", "!", "'"]]

    /// Long-press alternates, like the system keyboard
    static let alternates: [String: [String]] = [
        "a": ["à", "á", "â", "ä", "æ", "ã", "å", "ā"],
        "c": ["ç", "ć", "č"],
        "e": ["è", "é", "ê", "ë", "ē", "ė", "ę"],
        "i": ["ì", "į", "ī", "í", "ï", "î"],
        "l": ["ł"],
        "n": ["ñ", "ń"],
        "o": ["ò", "ó", "ô", "ö", "õ", "ø", "œ", "ō"],
        "s": ["ß", "ś", "š"],
        "u": ["ù", "ú", "û", "ü", "ū"],
        "y": ["ÿ"],
        "z": ["ž", "ź", "ż"],
        "-": ["–", "—", "•"],
        "/": ["\\"],
        "$": ["₽", "¥", "€", "¢", "£", "₩"],
        "&": ["§"],
        ".": ["…"],
        "?": ["¿"],
        "!": ["¡"],
        "'": ["‘", "’", "`"],
        "\"": ["„", "“", "”", "«", "»"],
        "0": ["°"],
        "%": ["‰"],
    ]

    /// Builds every key's frame for the current width and state.
    /// `globe`: the system wants an in-row switcher (no system strip below the keyboard).
    /// `entry`: typing into the keyboard's own field (emoji search, naming a paste item).
    static func keys(m: KBMetrics, layer: Layer, top: CGFloat, globe: Bool, entry: Bool) -> [KeyDef] {
        var out: [KeyDef] = []
        let rowY = { (r: Int) -> CGFloat in top + CGFloat(r) * (m.keyH + m.gapV) }
        let rows = layer == .letters ? letters : layer == .numbers ? numbers : symbols
        let p = m.pitch

        // Row 1: ten keys
        for (i, c) in rows[0].enumerated() {
            out.append(KeyDef(kind: .char(c), frame: CGRect(x: m.margin + CGFloat(i) * p, y: rowY(0), width: m.kw, height: m.keyH), row: 0))
        }
        // Row 2: nine letters offset half a key, or ten symbols
        if layer == .letters {
            for (i, c) in rows[1].enumerated() {
                out.append(KeyDef(kind: .char(c), frame: CGRect(x: m.margin + p / 2 + CGFloat(i) * p, y: rowY(1), width: m.kw, height: m.keyH), row: 1))
            }
        } else {
            for (i, c) in rows[1].enumerated() {
                out.append(KeyDef(kind: .char(c), frame: CGRect(x: m.margin + CGFloat(i) * p, y: rowY(1), width: m.kw, height: m.keyH), row: 1))
            }
        }
        // Row 3: shift (or #+= / 123), letters, delete
        let sideW = (1.15 * p).rounded(.toNearestOrEven)
        let leftKind: KeyKind = layer == .letters ? .shift : .layer(layer == .numbers ? .symbols : .numbers)
        out.append(KeyDef(kind: leftKind, frame: CGRect(x: m.margin, y: rowY(2), width: sideW, height: m.keyH), row: 2))
        if layer == .letters {
            for (i, c) in rows[2].enumerated() {
                out.append(KeyDef(kind: .char(c), frame: CGRect(x: m.margin + 1.5 * p + CGFloat(i) * p, y: rowY(2), width: m.kw, height: m.keyH), row: 2))
            }
        } else {
            let x0 = m.margin + 1.5 * p, x1 = m.width - m.margin - 1.5 * p
            let w = (x1 - x0 - 4 * m.gap) / 5
            for (i, c) in rows[2].enumerated() {
                out.append(KeyDef(kind: .char(c), frame: CGRect(x: x0 + CGFloat(i) * (w + m.gap), y: rowY(2), width: w, height: m.keyH), row: 2))
            }
        }
        out.append(KeyDef(kind: .delete, frame: CGRect(x: m.width - m.margin - sideW, y: rowY(2), width: sideW, height: m.keyH), row: 2))

        // Row 4
        let y = rowY(3)
        let modeKey: KeyKind = .layer(layer == .letters ? .numbers : .letters)
        let clipX = m.margin + 7.5 * p
        let retX = clipX + p
        let retW = m.width - m.margin - retX
        if entry {
            let lw = 1.5 * p - m.gap
            out.append(KeyDef(kind: modeKey, frame: CGRect(x: m.margin, y: y, width: lw, height: m.keyH), row: 3))
            let sx = m.margin + 1.5 * p
            out.append(KeyDef(kind: .space, frame: CGRect(x: sx, y: y, width: clipX - m.gap - sx, height: m.keyH), row: 3))
            out.append(KeyDef(kind: .ret, frame: CGRect(x: clipX, y: y, width: m.width - m.margin - clipX, height: m.keyH), row: 3))
        } else if globe {
            out.append(KeyDef(kind: modeKey, frame: CGRect(x: m.margin, y: y, width: m.kw, height: m.keyH), row: 3))
            out.append(KeyDef(kind: .globe, frame: CGRect(x: m.margin + p, y: y, width: m.kw, height: m.keyH), row: 3))
            out.append(KeyDef(kind: .emoji, frame: CGRect(x: m.margin + 2 * p, y: y, width: m.kw, height: m.keyH), row: 3))
            let sx = m.margin + 3 * p
            out.append(KeyDef(kind: .space, frame: CGRect(x: sx, y: y, width: clipX - m.gap - sx, height: m.keyH), row: 3))
            out.append(KeyDef(kind: .clip, frame: CGRect(x: clipX, y: y, width: m.kw, height: m.keyH), row: 3))
            out.append(KeyDef(kind: .ret, frame: CGRect(x: retX, y: y, width: retW, height: m.keyH), row: 3))
        } else {
            let lw = 1.5 * p - m.gap
            out.append(KeyDef(kind: modeKey, frame: CGRect(x: m.margin, y: y, width: lw, height: m.keyH), row: 3))
            out.append(KeyDef(kind: .emoji, frame: CGRect(x: m.margin + 1.5 * p, y: y, width: m.kw, height: m.keyH), row: 3))
            let sx = m.margin + 2.5 * p
            out.append(KeyDef(kind: .space, frame: CGRect(x: sx, y: y, width: clipX - m.gap - sx, height: m.keyH), row: 3))
            out.append(KeyDef(kind: .clip, frame: CGRect(x: clipX, y: y, width: m.kw, height: m.keyH), row: 3))
            out.append(KeyDef(kind: .ret, frame: CGRect(x: retX, y: y, width: retW, height: m.keyH), row: 3))
        }
        return out
    }
}
