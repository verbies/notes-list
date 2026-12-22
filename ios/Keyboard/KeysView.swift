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
    func keysTrackpadLine(_ dir: Int)
    func keysTrackpadActive(_ on: Bool)
    func keysFeedback()
    /// Chance of each letter coming next in the word being typed (nil at the start of a word)
    func keysLetterPriors() -> [Character: Double]?
}

/// The letter / number keys, handled the way the system keyboard handles them:
/// - a key types when your finger lifts, so you can slide to the right key
/// - when the next finger lands, every key still held is typed at once, in the order pressed (fast two-thumb typing)
/// - every letter has an invisible target that grows when that letter is likely to come next in
///   the word you're typing and shrinks when it isn't; the keys you see never move or change size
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
        var origin: CGPoint = .zero
        var lp: Timer?
        var rep: Timer?
        var repCount = 0
        var trackpad = false
        var lastX: CGFloat = 0
        var lastY: CGFloat = 0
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
        // No dead zone above the top row: a tap that lands a little high still types the key below it,
        // and only the upper part of the suggestions bar belongs to the bar
        let hasBar = top > KBMetrics.topNoBar + 1
        return point.y >= top - (hasBar ? 16 : 30)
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
            c.configure(kind: k.kind, title: nil, symbol: "custom.smiley", symbolPoint: 20.5, symbolWeight: .regular, font: .systemFont(ofSize: 16), palette: p, pressed: pressed)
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

    /// Like the system keyboard (Kocienda's "undisplayed hit regions"): first the nearest key in the row,
    /// gaps included. If that's a letter, nearby letters compete: how close the touch is to each key's
    /// centre, times how likely that letter is to come next in the word. Near a key's centre it always
    /// wins; on the line between two keys, the likelier letter does. Targets reset with each new word.
    private func keyIndex(at pt: CGPoint) -> Int? {
        guard !keys.isEmpty else { return nil }
        let rowH = metrics.keyH + metrics.gapV
        let r = max(0, min(3, Int(floor((pt.y - top + metrics.gapV / 2) / rowH))))
        var best: Int?, bestD = CGFloat.greatestFiniteMagnitude
        for (i, k) in keys.enumerated() where k.row == r {
            let d = pt.x < k.frame.minX ? k.frame.minX - pt.x : pt.x > k.frame.maxX ? pt.x - k.frame.maxX : 0
            let score = d * 1000 + abs(pt.x - k.frame.midX)
            if score < bestD { bestD = score; best = i }
        }
        // The space bar's target is bigger than the key, like the system keyboard's: it takes the whole gap
        // on either side and reaches up into the lower part of the gap above it
        if let sp = keys.firstIndex(where: { $0.kind == .space }) {
            let f = keys[sp].frame
            let wideX = pt.x >= f.minX - metrics.gap && pt.x <= f.maxX + metrics.gap
            if r == 3 && wideX && pt.x >= f.minX - metrics.gap * 0.95 && pt.x <= f.maxX + metrics.gap * 0.95 { return sp }
            // ...and reaches all the way up to the bottom edges of Z X C V B N M
            if r == 2 && pt.x >= f.minX && pt.x <= f.maxX && pt.y > f.minY - metrics.gapV { return sp }
        }
        guard let b = best, layer_ == .letters, isChar(b), let priors = delegate?.keysLetterPriors() else { return best }
        let sx = metrics.pitch * 0.38, sy = rowH * 0.38
        var win = b, winS = -1.0
        for (i, k) in keys.enumerated() {
            guard case .char(let s) = k.kind, let c = s.first else { continue }
            let dx = Double(pt.x - k.frame.midX), dy = Double(pt.y - k.frame.midY)
            if abs(dx) > Double(metrics.pitch) * 1.6 || abs(dy) > Double(rowH) * 1.3 { continue }
            let near = exp(-(dx * dx) / (2 * Double(sx * sx)) - (dy * dy) / (2 * Double(sy * sy)))
            let likely = min(4.0, max(0.5, 0.5 + 0.5 * 26 * (priors[c] ?? 0)))
            let sc = near * likely
            if sc > winS { winS = sc; win = i }
        }
        return win
    }

    // MARK: Touches

    /// How many key presses iOS cancelled mid-tap that were typed anyway (shown in the keyboard's settings)
    static var recovered = 0
    static var pressed = 0

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {
        // Forget any press that never got an end (iOS can drop one), so it can't type later by surprise
        let now = CACurrentMediaTime()
        for (id, tr) in tracks where now - tr.start > 2.5 && !tr.trackpad && !tr.accent && !tr.globe && tr.rep == nil {
            tr.stop(); tracks[id] = nil
        }
        // Two fingers landing in the same instant: handle them in the order they touched down, left to right on ties
        let ordered = touches.sorted { $0.timestamp != $1.timestamp ? $0.timestamp < $1.timestamp : $0.location(in: self).x < $1.location(in: self).x }
        for t in ordered {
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
            tr.origin = pt
            tracks[ObjectIdentifier(t)] = tr
            Self.pressed += 1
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
            tr.lastY = touch.location(in: self).y
            tr.lp = Timer.scheduledTimer(withTimeInterval: 0.35, repeats: false) { [weak self, weak tr] _ in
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
                // Hold space and slide: the cursor follows, a character every 7 pt, a line every 22 pt
                let step: CGFloat = 7
                let n = Int((pt.x - tr.lastX) / step)
                if n != 0 { tr.lastX += CGFloat(n) * step; delegate?.keysTrackpad(n) }
                let lines = Int((pt.y - tr.lastY) / 22)
                if lines != 0 {
                    tr.lastY += CGFloat(lines) * 22
                    for _ in 0..<abs(lines) { delegate?.keysTrackpadLine(lines > 0 ? 1 : -1) }
                }
            } else if case .char = keys[tr.key].kind,
                      hypot(pt.x - tr.origin.x, pt.y - tr.origin.y) > metrics.pitch * 0.6,   // a thumb rolling as it lifts keeps its key
                      let j = keyIndex(at: pt), j != tr.key, case .char(let s) = keys[j].kind {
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

    /// iOS sometimes cancels a touch partway (its own gesture checks), which used to drop the letter.
    /// A quick tap that gets cancelled is still a key press, so it's typed.
    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent?) {
        for t in touches {
            guard let tr = tracks.removeValue(forKey: ObjectIdentifier(t)) else { continue }
            tr.stop()
            if !tr.done && !tr.accent && !tr.trackpad && !tr.globe && tr.key < keys.count && Self.rollsOver(keys[tr.key].kind)
                && CACurrentMediaTime() - tr.start < 0.6 {
                Self.recovered += 1
                commit(tr)
            } else {
                finishVisuals(tr)
            }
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
