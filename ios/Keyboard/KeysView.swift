import UIKit

protocol KeysViewDelegate: AnyObject {
    func keysChar(_ s: String)
    func keysDelete(count: Int)
    func keysSpace()
    func keysReturn()
    func keysShift()
    func keysLayer(_ l: Layer)
    func keysEmoji()
    func keysClip()
    func keysGlobe()
    func keysTrackpad(_ steps: Int)
    func keysTrackpadActive(_ on: Bool)
    func keysFeedback()
    func keysPreviousChar() -> Character?
}

/// The letter / number keys, handled the way the system keyboard handles them:
/// - a key types when your finger lifts, so you can slide to the right key
/// - when the next finger lands, every key still held is typed at once, in the order pressed (fast two-thumb typing)
/// - the nearest key wins, gaps included, and a tap on the line between two letters leans toward
///   the letter that more often follows the previous one in English
/// - hold delete to repeat, hold space to move the cursor, hold a letter for accents,
///   hold 123 for the switch-keyboard button
final class KeysView: UIView {
    weak var delegate: KeysViewDelegate?

    // State set by the controller
    var palette = KBPalette.dark
    var layer_: Layer = .letters
    var shift: ShiftState = .off
    var lowercaseKeys = true
    var entry = false
    var top: CGFloat = KBMetrics.topNoBar
    var fit: KBMetrics?
    /// iOS insets third-party keyboards a few points from the screen edges; keys are laid out
    /// for the full screen width and shifted back by this much, so each lands where Apple's does
    var xShift: CGFloat = 0
    var returnTitle: String? = nil
    var returnBlue = false
    var returnDimmed = false

    private(set) var keys: [KeyDef] = []
    private var caps: [KeyCapView] = []
    private var metrics = KBMetrics(width: 390)
    private let popup = KeyPopupView()
    private var accent: AccentPickerView?
    private let globePop = GlobePopup()

    private final class Track {
        var key: Int
        let start = CACurrentMediaTime()
        var lp: Timer?
        var rep: Timer?
        var repCount = 0
        var trackpad = false
        var lastX: CGFloat = 0
        var accent = false
        var globe = false
        var done = false
        init(key: Int) { self.key = key }
        func stop() { lp?.invalidate(); rep?.invalidate(); lp = nil; rep = nil }
    }
    private var tracks: [ObjectIdentifier: Track] = [:]

    override init(frame: CGRect) {
        super.init(frame: frame)
        isMultipleTouchEnabled = true
        isExclusiveTouch = false
        clipsToBounds = false
        popup.isHidden = true
        globePop.isHidden = true
        addSubview(popup)
        addSubview(globePop)
    }
    required init?(coder: NSCoder) { fatalError() }

    // MARK: Layout

    func reload() {
        metrics = fit ?? KBMetrics(width: bounds.width)
        keys = KeyboardLayout.keys(m: metrics, layer: layer_, top: top, entry: entry)
        if xShift != 0 { for i in keys.indices { keys[i].frame.origin.x += xShift } }
        while caps.count < keys.count { let c = KeyCapView(); insertSubview(c, at: 0); caps.append(c) }
        for (i, c) in caps.enumerated() {
            if i < keys.count { c.isHidden = false; c.frame = keys[i].frame; paint(i, pressed: false) }
            else { c.isHidden = true }
        }
        globePop.isHidden = true
        bringSubviewToFront(popup)
        bringSubviewToFront(globePop)
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        if keys.isEmpty { reload() }
    }

    /// Taps above the keys go to the suggestions bar underneath
    override func point(inside point: CGPoint, with event: UIEvent?) -> Bool {
        guard super.point(inside: point, with: event) else { return false }
        if !globePop.isHidden && globePop.frame.contains(point) { return true }
        let hasBar = top > KBMetrics.topNoBar + 1
        return point.y >= top - metrics.gapV / 2 - (hasBar ? 0 : 12)
    }

    private var upper: Bool { shift != .off }

    func display(_ s: String) -> String { upper && layer_ == .letters ? s.uppercased() : s }
    private func capLabel(_ s: String) -> String { layer_ == .letters && (upper || !lowercaseKeys) ? s.uppercased() : s }

    private func paint(_ i: Int, pressed: Bool) {
        let k = keys[i], c = caps[i], p = palette
        let d = p.textDelta, w = p.weight
        c.labelOffsetY = 0
        switch k.kind {
        case .char(let s):
            let letter = layer_ == .letters
            let shown = capLabel(s)
            c.labelOffsetY = letter && shown == s.lowercased() && shown != s.uppercased() ? -1 : 0
            c.configure(kind: k.kind, title: shown, symbol: nil,
                        font: .systemFont(ofSize: (letter ? 22.5 : 22) + d, weight: w),
                        palette: p, pressed: !p.popups && pressed)
        case .shift:
            let sym = shift == .locked ? "capslock.fill" : shift == .on ? "shift.fill" : "shift"
            c.configure(kind: k.kind, title: nil, symbol: sym, symbolPoint: 19.5, symbolWeight: .regular, font: .systemFont(ofSize: 16), palette: p, pressed: pressed)
        case .delete:
            c.configure(kind: k.kind, title: nil, symbol: pressed ? "delete.left.fill" : "delete.left", symbolPoint: 19.5, symbolWeight: .regular, font: .systemFont(ofSize: 16), palette: p, pressed: pressed)
        case .space:
            c.configure(kind: k.kind, title: nil, symbol: nil, font: .systemFont(ofSize: 16), palette: p, pressed: pressed)
        case .ret:
            if let t = returnTitle {
                c.configure(kind: k.kind, title: t, symbol: nil, font: .systemFont(ofSize: 16 + d, weight: w), palette: p, pressed: pressed, blue: returnBlue && !returnDimmed, dimmed: returnDimmed)
            } else {
                c.configure(kind: k.kind, title: nil, symbol: "return.left", symbolPoint: 19.5, symbolWeight: .regular, font: .systemFont(ofSize: 16), palette: p, pressed: pressed, dimmed: returnDimmed)
            }
        case .layer(let l):
            let t = l == .numbers ? "123" : l == .symbols ? "#+=" : "ABC"
            c.configure(kind: k.kind, title: t, symbol: nil, font: .systemFont(ofSize: 16 + d, weight: w), palette: p, pressed: pressed)
        case .emoji:
            c.configure(kind: k.kind, title: nil, symbol: "face.smiling.inverse", symbolPoint: 20.5, symbolWeight: .regular, font: .systemFont(ofSize: 16), palette: p, pressed: pressed)
        case .clip:
            c.configure(kind: k.kind, title: nil, symbol: "doc.on.clipboard", symbolPoint: 19, symbolWeight: .regular, font: .systemFont(ofSize: 16), palette: p, pressed: pressed)
        }
    }

    func repaint() { for i in keys.indices { paint(i, pressed: false) } }

    func setTrackpadLook(_ on: Bool) {
        UIView.animate(withDuration: 0.15) {
            for c in self.caps { c.label.alpha = on ? 0 : 1; c.icon.alpha = on ? 0 : 1 }
        }
    }

    // MARK: Which key did the finger mean?

    private func keyIndex(at pt: CGPoint) -> Int? {
        guard !keys.isEmpty else { return nil }
        let rowH = metrics.keyH + metrics.gapV
        let r = max(0, min(3, Int(floor((pt.y - top + metrics.gapV / 2) / rowH))))
        var best: Int?, bestD = CGFloat.greatestFiniteMagnitude, second: Int?, secondD = CGFloat.greatestFiniteMagnitude
        for (i, k) in keys.enumerated() where k.row == r {
            let d = pt.x < k.frame.minX ? k.frame.minX - pt.x : pt.x > k.frame.maxX ? pt.x - k.frame.maxX : 0
            let score = d * 1000 + abs(pt.x - k.frame.midX)
            if score < bestD { second = best; secondD = bestD; bestD = score; best = i }
            else if score < secondD { secondD = score; second = i }
        }
        // Near the line between two letters: lean toward the likelier next letter
        if let b = best, let s = second, layer_ == .letters,
           case .char(let cb) = keys[b].kind, case .char(let cs) = keys[s].kind,
           abs(keys[s].frame.midX - keys[b].frame.midX) < metrics.pitch * 1.2,
           let prev = delegate?.keysPreviousChar() {
            let kb = keys[b].frame
            let edge = min(abs(pt.x - kb.minX), abs(pt.x - kb.maxX))
            let inside = pt.x >= kb.minX && pt.x <= kb.maxX
            if !inside || edge < kb.width * 0.2 {
                if Bigrams.weight(prev, cs) > Bigrams.weight(prev, cb) * 2.5 { return s }
            }
        }
        return best
    }

    // MARK: Touches

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {
        for t in touches {
            let pt = t.location(in: self)
            if !globePop.isHidden {
                if globePop.frame.contains(pt) { globePop.isHidden = true; delegate?.keysGlobe(); continue }
                globePop.isHidden = true
            }
            guard let i = keyIndex(at: pt) else { continue }
            // Another finger lands: type everything still held, oldest first
            let pending = tracks.values
                .filter { !$0.accent && !$0.trackpad && !$0.globe && !$0.done && Self.rollsOver(keys[$0.key].kind) }
                .sorted { $0.start < $1.start }
            for tr in pending {
                tr.stop()
                commit(tr)
                tr.done = true
            }
            let tr = Track(key: i)
            tracks[ObjectIdentifier(t)] = tr
            begin(tr, touch: t)
        }
    }

    private static func rollsOver(_ k: KeyKind) -> Bool {
        switch k { case .char, .space, .ret: return true; default: return false }
    }

    private func begin(_ tr: Track, touch: UITouch) {
        let k = keys[tr.key]
        switch k.kind {
        case .char(let s):
            if palette.popups { showPopup(tr.key) } else { paint(tr.key, pressed: true) }
            scheduleAccents(tr, s)
        case .delete:
            paint(tr.key, pressed: true)
            delegate?.keysDelete(count: 0)
            tr.rep = Timer.scheduledTimer(withTimeInterval: 0.45, repeats: false) { [weak self, weak tr] _ in
                guard let self, let tr else { return }
                tr.rep = Timer.scheduledTimer(withTimeInterval: 0.085, repeats: true) { [weak self, weak tr] _ in
                    guard let self, let tr else { return }
                    tr.repCount += 1
                    self.delegate?.keysDelete(count: tr.repCount)
                }
            }
        case .space:
            paint(tr.key, pressed: true)
            tr.lastX = touch.location(in: self).x
            tr.lp = Timer.scheduledTimer(withTimeInterval: 0.42, repeats: false) { [weak self, weak tr] _ in
                guard let self, let tr, !tr.done else { return }
                tr.trackpad = true
                self.paint(tr.key, pressed: false)
                self.setTrackpadLook(true)
                self.delegate?.keysTrackpadActive(true)
            }
        case .shift:
            delegate?.keysShift()     // shift reacts on touch-down, like the system keyboard
            paint(tr.key, pressed: true)
        case .layer:
            paint(tr.key, pressed: true)
            if k.row == 3 {
                tr.lp = Timer.scheduledTimer(withTimeInterval: 0.45, repeats: false) { [weak self, weak tr] _ in
                    guard let self, let tr, !tr.done else { return }
                    tr.globe = true
                    self.paint(tr.key, pressed: false)
                    self.globePop.show(above: self.keys[tr.key].frame, palette: self.palette)
                    self.bringSubviewToFront(self.globePop)
                }
            }
        default:
            paint(tr.key, pressed: true)
        }
        delegate?.keysFeedback()
    }

    private func scheduleAccents(_ tr: Track, _ s: String) {
        tr.lp?.invalidate()
        guard let alts = KeyboardLayout.alternates[s] else { return }
        tr.lp = Timer.scheduledTimer(withTimeInterval: 0.42, repeats: false) { [weak self, weak tr] _ in
            guard let self, let tr, !tr.done else { return }
            self.popup.isHidden = true
            let opts = alts.map { self.display($0) }
            let a = AccentPickerView(options: opts, key: self.keys[tr.key].frame, in: self.bounds,
                                     cellWidth: max(30, self.metrics.kw), palette: self.palette)
            self.addSubview(a)
            self.accent = a
            tr.accent = true
        }
    }

    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent?) {
        for t in touches {
            guard let tr = tracks[ObjectIdentifier(t)], !tr.done else { continue }
            let pt = t.location(in: self)
            if tr.accent, let a = accent {
                a.select(atX: pt.x, palette: palette)
            } else if tr.globe {
                globePop.highlight(globePop.frame.insetBy(dx: -10, dy: -10).contains(pt))
            } else if tr.trackpad {
                let step: CGFloat = 8
                let n = Int((pt.x - tr.lastX) / step)
                if n != 0 { tr.lastX += CGFloat(n) * step; delegate?.keysTrackpad(n) }
            } else if case .char = keys[tr.key].kind, let j = keyIndex(at: pt), j != tr.key, case .char(let s) = keys[j].kind {
                if !palette.popups { paint(tr.key, pressed: false); paint(j, pressed: true) }
                tr.key = j
                if palette.popups { showPopup(j) }
                scheduleAccents(tr, s)
            }
        }
    }

    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent?) {
        for t in touches {
            guard let tr = tracks.removeValue(forKey: ObjectIdentifier(t)) else { continue }
            tr.stop()
            if tr.done { continue }
            if tr.globe {
                if globePop.isHighlighted { globePop.isHidden = true; delegate?.keysGlobe() }
                finishVisuals(tr)
                continue
            }
            commit(tr)
        }
    }

    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent?) {
        for t in touches {
            guard let tr = tracks.removeValue(forKey: ObjectIdentifier(t)) else { continue }
            tr.stop()
            finishVisuals(tr)
        }
    }

    private func commit(_ tr: Track) {
        guard tr.key < keys.count else { return }
        let k = keys[tr.key]
        switch k.kind {
        case .char(let s):
            if tr.accent, let a = accent { delegate?.keysChar(a.choice) } else { delegate?.keysChar(display(s)) }
        case .space: if !tr.trackpad { delegate?.keysSpace() }
        case .ret: delegate?.keysReturn()
        case .layer(let l): delegate?.keysLayer(l)
        case .emoji: delegate?.keysEmoji()
        case .clip: delegate?.keysClip()
        default: break
        }
        finishVisuals(tr)
    }

    private func finishVisuals(_ tr: Track) {
        if tr.accent { accent?.removeFromSuperview(); accent = nil }
        if tr.trackpad { setTrackpadLook(false); delegate?.keysTrackpadActive(false) }
        if !tracks.values.contains(where: { !$0.done && isChar($0.key) }) { popup.isHidden = true }
        if tr.key < keys.count { paint(tr.key, pressed: false) }
    }

    private func isChar(_ i: Int) -> Bool {
        guard i < keys.count else { return false }
        if case .char = keys[i].kind { return true }
        return false
    }

    private func showPopup(_ i: Int) {
        guard case .char(let s) = keys[i].kind else { return }
        popup.show(text: capLabel(s), key: keys[i].frame, in: bounds, palette: palette)
        bringSubviewToFront(popup)
    }
}

/// Hold 123: the switch-keyboard button
final class GlobePopup: UIView {
    private let icon = UIImageView()
    private let label = UILabel()
    private var palette = KBPalette.dark
    private(set) var isHighlighted = false

    override init(frame: CGRect) {
        super.init(frame: frame)
        isUserInteractionEnabled = false
        layer.cornerRadius = 12
        layer.cornerCurve = .continuous
        layer.shadowColor = UIColor.black.cgColor
        layer.shadowOpacity = 0.35
        layer.shadowRadius = 6
        layer.shadowOffset = CGSize(width: 0, height: 2)
        icon.image = UIImage(systemName: "globe", withConfiguration: UIImage.SymbolConfiguration(pointSize: 20, weight: .regular))
        icon.contentMode = .center
        label.text = "Next keyboard"
        label.font = .systemFont(ofSize: 15, weight: .medium)
        addSubview(icon)
        addSubview(label)
    }
    required init?(coder: NSCoder) { fatalError() }

    func show(above k: CGRect, palette p: KBPalette) {
        palette = p
        let w: CGFloat = 170, h: CGFloat = 48
        frame = CGRect(x: k.minX, y: max(0, k.minY - h - 8), width: w, height: h)
        layer.shadowPath = UIBezierPath(roundedRect: bounds, cornerRadius: 12).cgPath
        icon.frame = CGRect(x: 10, y: 0, width: 32, height: h)
        label.frame = CGRect(x: 46, y: 0, width: w - 52, height: h)
        highlight(false)
        isHidden = false
    }

    func highlight(_ on: Bool) {
        isHighlighted = on
        backgroundColor = on ? palette.blue : palette.popup
        icon.tintColor = on ? .white : palette.text
        label.textColor = on ? .white : palette.text
    }
}

/// How often one letter follows another in English, used only to settle taps on the line between two keys
enum Bigrams {
    private static let common: [String: Double] = {
        // Frequent English letter pairs (per 1,000 pairs, rounded)
        let list = "th 27 he 23 in 20 er 18 an 16 re 14 nd 13 on 13 en 12 at 12 ou 11 ed 11 ha 11 to 11 or 10 it 10 is 10 hi 10 es 10 ng 9 st 9 ar 9 te 9 se 8 nt 8 ve 8 al 8 le 8 ea 7 ti 7 me 7 of 7 sa 6 ro 6 ri 6 de 6 co 6 ne 6 li 6 ra 6 ce 6 io 6 ic 6 ma 5 ll 5 be 5 ch 5 si 5 ur 5 om 5 la 5 el 5 ta 5 di 5 ec 5 ss 4 et 4 ns 4 ow 4 no 4 ca 4 ge 4 us 4 we 4 ac 4 ut 4 so 4 ad 4 wa 4 ho 4 as 4 ee 4 oo 4 lo 4 il 4 ol 4 pe 4 ot 4 ct 4 ie 4 mo 4 un 4 fo 3 wh 3 sh 3 ld 3 tr 3 pr 3 yo 3 ay 3 ly 3 ke 3 ki 3 ok 3 ck 3 ex 3 ue 3 id 3 im 3 ip 3 op 3 pl 3 po 3 ry 3 rt 3 rs 3 qu 3 ab 3 ag 3 bo 3 bu 3 da 3 do 3 em 3 ev 3 fe 3 fi 3 fr 3 ga 3 go 3 gr 3 ir 3 iv 3 na 3 ni 3 nc 3 oc 3 od 3 og 3 os 3 pa 3 pi 3 rd 3 ru 3 sp 3 su 3 tt 3 ty 3 ul 3 um 3 up 3 vi 3 wi 3 ye 3"
        var m: [String: Double] = [:]
        let parts = list.split(separator: " ")
        var i = 0
        while i + 1 < parts.count { m[String(parts[i])] = Double(parts[i + 1]) ?? 1; i += 2 }
        return m
    }()

    static func weight(_ prev: Character, _ next: String) -> Double {
        let p = String(prev).lowercased()
        guard p.count == 1, let c = p.first, c.isLetter else { return 1 }
        return common[p + next.lowercased()] ?? 0.6
    }
}
