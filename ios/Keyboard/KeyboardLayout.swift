import UIKit

// Geometry measured pixel-by-pixel from the system keyboard on iPhone Duo (iOS 27, dark):
// 37 pt keys on a 43.5 pt pitch, 19 pt side margins, 45 pt tall rows 11 pt apart,
// first row 50 pt below the top, 9 pt circular corners, 22 pt letters.

enum Layer { case letters, numbers, symbols }

enum ShiftState { case off, on, locked }

/// Fields where the system keyboard changes its bottom row
enum FieldKind { case text, email, url, web }

enum KeyKind: Equatable {
    case char(String)
    case shift
    case delete
    case space
    case ret
    case layer(Layer)
    case emoji
    case clip
}

struct KeyDef {
    var kind: KeyKind
    var frame: CGRect
    var row: Int
}

// MARK: Look

struct KBPalette {
    var key: UIColor
    var keyPressed: UIColor
    var popup: UIColor
    var text: UIColor
    var sub: UIColor
    var divider: UIColor
    var blue: UIColor              // accent: return key, selection, links
    var shadow: UIColor
    var panelChip: UIColor
    var dark: Bool
    var background: UIColor? = nil // nil: the system keyboard backdrop shows through
    var radius: CGFloat = 9
    var pill = false
    var border: UIColor? = nil
    var borderWidth: CGFloat = 0
    var weight: UIFont.Weight = .regular
    var textDelta: CGFloat = 0
    var popups = true
    var gen = 0                    // bumped on every theme change so keys repaint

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

    /// Builds the look from your theme settings
    static func make(_ t: KBTheme, systemDark: Bool) -> KBPalette {
        var p: KBPalette
        if let pr = KBTheme.presets.first(where: { $0.id == t.preset }), let bg = pr.bg, let key = pr.key, let tx = pr.text {
            let b = UIColor(hex: bg), k = UIColor(hex: key), x = UIColor(hex: tx)
            p = KBPalette(key: k, keyPressed: k.mixed(with: x, 0.25), popup: k.mixed(with: x, 0.1), text: x,
                          sub: x.withAlphaComponent(0.6), divider: x.withAlphaComponent(0.12),
                          blue: .systemBlue, shadow: pr.dark ? .clear : UIColor(white: 0, alpha: 0.18),
                          panelChip: x.withAlphaComponent(0.1), dark: pr.dark)
            p.background = b
        } else {
            p = systemDark ? .dark : .light
        }
        p.blue = UIColor(hex: t.accent)
        switch t.keyStyle {
        case "glass":
            p.key = p.key.withAlphaComponent(0.55)
            p.border = p.text.withAlphaComponent(0.14); p.borderWidth = 0.5
        case "outline":
            p.key = .clear
            p.keyPressed = p.text.withAlphaComponent(0.18)
            p.border = p.text.withAlphaComponent(0.32); p.borderWidth = 1
            p.shadow = .clear
        case "flat":
            let base = p.background ?? (p.dark ? UIColor(white: 33 / 255, alpha: 1) : UIColor(white: 0.84, alpha: 1))
            p.key = base.mixed(with: p.text, 0.08)
            p.shadow = .clear
        default: break
        }
        switch t.shape {
        case "round": p.radius = 14
        case "square": p.radius = 4
        case "pill": p.pill = true
        default: p.radius = 9
        }
        p.weight = t.weight == "semibold" ? .semibold : t.weight == "medium" ? .medium : .regular
        p.textDelta = t.textSize == "s" ? -1.5 : t.textSize == "l" ? 1.5 : 0
        p.popups = t.popups
        return p
    }
}

/// Theming, kept in the keyboard itself (works even when the app can't share settings)
struct KBTheme: Codable, Equatable {
    var preset = "apple"
    var keyStyle = "solid"      // solid, glass, outline, flat
    var shape = "apple"         // apple, round, square, pill
    var accent = "#0A84FF"
    var weight = "regular"      // regular, medium, semibold
    var textSize = "m"          // s, m, l
    var popups = true
    var sound = true
    var lowercase = true
    var autocorrect = true
    var swipe = true            // slide to type
    var smart = true            // smart punctuation
    var learnTouch = true       // learn where your thumbs land
    var hand = "off"            // one-handed: off, left, right

    init() {}
    /// Reads older saved settings too, so adding an option never resets your theme
    init(from d: Decoder) throws {
        let c = try d.container(keyedBy: CodingKeys.self)
        let z = KBTheme.blank
        preset = (try? c.decode(String.self, forKey: .preset)) ?? z.preset
        keyStyle = (try? c.decode(String.self, forKey: .keyStyle)) ?? z.keyStyle
        shape = (try? c.decode(String.self, forKey: .shape)) ?? z.shape
        accent = (try? c.decode(String.self, forKey: .accent)) ?? z.accent
        weight = (try? c.decode(String.self, forKey: .weight)) ?? z.weight
        textSize = (try? c.decode(String.self, forKey: .textSize)) ?? z.textSize
        popups = (try? c.decode(Bool.self, forKey: .popups)) ?? z.popups
        sound = (try? c.decode(Bool.self, forKey: .sound)) ?? z.sound
        lowercase = (try? c.decode(Bool.self, forKey: .lowercase)) ?? z.lowercase
        autocorrect = (try? c.decode(Bool.self, forKey: .autocorrect)) ?? z.autocorrect
        swipe = (try? c.decode(Bool.self, forKey: .swipe)) ?? z.swipe
        smart = (try? c.decode(Bool.self, forKey: .smart)) ?? z.smart
        learnTouch = (try? c.decode(Bool.self, forKey: .learnTouch)) ?? z.learnTouch
        hand = (try? c.decode(String.self, forKey: .hand)) ?? z.hand
    }
    private static let blank = KBTheme()

    struct Preset { let id: String; let name: String; let bg: String?; let key: String?; let text: String?; let dark: Bool }
    static let presets: [Preset] = [
        Preset(id: "apple", name: "Apple", bg: nil, key: nil, text: nil, dark: true),
        Preset(id: "oled", name: "OLED", bg: "#000000", key: "#1C1C1E", text: "#FFFFFF", dark: true),
        Preset(id: "graphite", name: "Graphite", bg: "#2A2A2D", key: "#505056", text: "#FFFFFF", dark: true),
        Preset(id: "midnight", name: "Midnight", bg: "#0D1222", key: "#222B47", text: "#E8ECFF", dark: true),
        Preset(id: "ocean", name: "Ocean", bg: "#06202E", key: "#0F4057", text: "#E3F6FF", dark: true),
        Preset(id: "forest", name: "Forest", bg: "#0D1D15", key: "#1F4030", text: "#E6F5EC", dark: true),
        Preset(id: "rose", name: "Rose", bg: "#260D15", key: "#4E1D2B", text: "#FFE8EF", dark: true),
        Preset(id: "sunset", name: "Sunset", bg: "#26140A", key: "#5B2E12", text: "#FFF0E4", dark: true),
        Preset(id: "lavender", name: "Lavender", bg: "#19142B", key: "#3B3063", text: "#F0EBFF", dark: true),
        Preset(id: "paper", name: "Paper", bg: "#E9E5DC", key: "#FFFDF8", text: "#2B2B2B", dark: false),
        Preset(id: "mint", name: "Mint", bg: "#DDEFE6", key: "#FFFFFF", text: "#103322", dark: false),
    ]
    static let accents = ["#0A84FF", "#30D158", "#FF9F0A", "#FF375F", "#BF5AF2", "#64D2FF", "#FFD60A", "#8E8E93"]
}

/// Everything the keyboard's own settings menu controls
struct KBPrefs: Codable {
    var kb = SharedKB()
    var theme = KBTheme()

    init() {}
    init(from d: Decoder) throws {
        let c = try d.container(keyedBy: CodingKeys.self)
        kb = (try? c.decode(SharedKB.self, forKey: .kb)) ?? SharedKB()
        theme = (try? c.decode(KBTheme.self, forKey: .theme)) ?? KBTheme()
    }

    static func load() -> KBPrefs {
        if let d = UserDefaults.standard.data(forKey: "kbPrefs"), let p = try? JSONDecoder().decode(KBPrefs.self, from: d) { return p }
        var p = KBPrefs()
        // First run: start from the app's settings if they can be read
        if SharedStore.container != nil, let k = SharedStore.read(SharedKB.self, "kb.json") { p.kb = k }
        return p
    }
    func save() { UserDefaults.standard.set(try? JSONEncoder().encode(self), forKey: "kbPrefs") }
}

extension UIColor {
    convenience init(hex: String) {
        let (r, g, b) = hexRGB(hex) ?? (0.5, 0.5, 0.5)
        self.init(red: r, green: g, blue: b, alpha: 1)
    }
    func mixed(with o: UIColor, _ t: CGFloat) -> UIColor {
        var r1: CGFloat = 0, g1: CGFloat = 0, b1: CGFloat = 0, a1: CGFloat = 0
        var r2: CGFloat = 0, g2: CGFloat = 0, b2: CGFloat = 0, a2: CGFloat = 0
        getRed(&r1, green: &g1, blue: &b1, alpha: &a1)
        o.getRed(&r2, green: &g2, blue: &b2, alpha: &a2)
        return UIColor(red: r1 + (r2 - r1) * t, green: g1 + (g2 - g1) * t, blue: b1 + (b2 - b1) * t, alpha: a1)
    }
}

// MARK: Metrics

struct KBMetrics {
    let width: CGFloat
    let gap: CGFloat
    let kw: CGFloat
    var keyH: CGFloat
    var gapV: CGFloat
    let margin: CGFloat

    var pitch: CGFloat { kw + gap }
    var rowsHeight: CGFloat { 4 * keyH + 3 * gapV }
    static let barHeight: CGFloat = 46
    static let topWithBar: CGFloat = 50
    static let topNoBar: CGFloat = 10

    init(width: CGFloat) {
        self.width = width
        if width >= 700 {                      // iPad, iPhone Duo opened up
            gap = 7; keyH = 45; gapV = 9
            kw = min(80, (width - 28 - 9 * 7) / 10)
        } else if width >= 430 {               // iPhone Duo folded (measured), Pro Max
            gap = 6.48; keyH = 45; gapV = 11
            kw = min(37, (width - 38 - 9 * 6.48) / 10)
        } else {                               // regular iPhones
            gap = 6; keyH = 42.7; gapV = 11.3
            kw = min(33.3, (width - 13.4 - 9 * 6) / 10)
        }
        margin = (((width - 10 * kw - 9 * gap) / 2) * 3).rounded() / 3     // on a pixel boundary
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

    func content(bar: Bool) -> CGFloat { (bar ? Self.topWithBar : Self.topNoBar) + rowsHeight }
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
        ".com": [".net", ".org", ".edu", ".us"],
    ]

    /// Builds every key's frame. Bottom row matches the system keyboard without a globe key:
    /// wide 123, emoji, space, clipboard (where the mic is), return.
    static func keys(m: KBMetrics, layer: Layer, top: CGFloat, entry: Bool, field: FieldKind = .text) -> [KeyDef] {
        var out: [KeyDef] = []
        let rowY = { (r: Int) -> CGFloat in top + CGFloat(r) * (m.keyH + m.gapV) }
        let rows = layer == .letters ? letters : layer == .numbers ? numbers : symbols
        let p = m.pitch

        for (i, c) in rows[0].enumerated() {
            out.append(KeyDef(kind: .char(c), frame: CGRect(x: m.margin + CGFloat(i) * p, y: rowY(0), width: m.kw, height: m.keyH), row: 0))
        }
        for (i, c) in rows[1].enumerated() {
            let x = layer == .letters ? m.margin + p / 2 + CGFloat(i) * p : m.margin + CGFloat(i) * p
            out.append(KeyDef(kind: .char(c), frame: CGRect(x: x, y: rowY(1), width: m.kw, height: m.keyH), row: 1))
        }
        let sideW = 1.5 * p - m.gap - (p * 0.35 - m.gap)   // 1.15 pitch: shift and delete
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
        let right = m.width - m.margin
        out.append(KeyDef(kind: .delete, frame: CGRect(x: right - sideW, y: rowY(2), width: sideW, height: m.keyH), row: 2))

        // Row 4
        let y = rowY(3)
        let modeKey: KeyKind = .layer(layer == .letters ? .numbers : .letters)
        let modeW = 1.5 * p - m.gap                  // ends where Z ends its left gap
        let clipX = m.margin + 7.5 * p               // lines up with M
        let retX = clipX + p
        out.append(KeyDef(kind: modeKey, frame: CGRect(x: m.margin, y: y, width: modeW, height: m.keyH), row: 3))
        if entry {
            let sx = m.margin + 1.5 * p
            out.append(KeyDef(kind: .space, frame: CGRect(x: sx, y: y, width: clipX - m.gap - sx, height: m.keyH), row: 3))
            out.append(KeyDef(kind: .ret, frame: CGRect(x: clipX, y: y, width: right - clipX, height: m.keyH), row: 3))
        } else {
            out.append(KeyDef(kind: .emoji, frame: CGRect(x: m.margin + 1.5 * p, y: y, width: m.kw, height: m.keyH), row: 3))
            let sx = m.margin + 2.5 * p
            // Email fields get @ and a period, web addresses get . / .com, web search gets a period
            let extra: [String] = field == .email ? ["@", "."] : field == .url ? [".", "/", ".com"] : field == .web ? ["."] : []
            let ex = clipX - CGFloat(extra.count) * p
            out.append(KeyDef(kind: .space, frame: CGRect(x: sx, y: y, width: ex - m.gap - sx, height: m.keyH), row: 3))
            for (i, c) in extra.enumerated() {
                out.append(KeyDef(kind: .char(c), frame: CGRect(x: ex + CGFloat(i) * p, y: y, width: m.kw, height: m.keyH), row: 3))
            }
            out.append(KeyDef(kind: .clip, frame: CGRect(x: clipX, y: y, width: m.kw, height: m.keyH), row: 3))
            out.append(KeyDef(kind: .ret, frame: CGRect(x: retX, y: y, width: right - retX, height: m.keyH), row: 3))
        }
        return out
    }
}
