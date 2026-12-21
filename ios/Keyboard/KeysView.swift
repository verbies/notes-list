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
    func keysTrackpad(_ steps: Int)
    func keysTrackpadActive(_ on: Bool)
    func keysFeedback()
}

/// The letter / number keys. Handles touches the way the system keyboard does: keys fire on lift,
/// a second finger commits the first one (fast two-thumb typing), letters show a popup,
/// hold delete to repeat, hold space to move the cursor, hold a letter for accents.
final class KeysView: UIView {
    weak var delegate: KeysViewDelegate?

    // State set by the controller
    var palette = KBPalette.dark
    var layer_: Layer = .letters
    var shift: ShiftState = .off
    var showGlobe = false
    var entry = false
    var top: CGFloat = KBMetrics.topNoBar
    /// Fitted to the height iOS gives the keyboard (set by the controller before reload)
    var fit: KBMetrics?
    var returnTitle: String? = nil       // nil → return arrow
    var returnBlue = false
    var returnDimmed = false

    let globeControl = UIControl()
    private(set) var keys: [KeyDef] = []
    private var caps: [KeyCapView] = []
    private var metrics = KBMetrics(width: 390)
    private let popup = KeyPopupView()
    private var accent: AccentPickerView?

    private final class Track {
        var key: Int
        var lp: Timer?
        var rep: Timer?
        var repCount = 0
        var trackpad = false
        var lastX: CGFloat = 0
        var accent = false
        init(key: Int) { self.key = key }
        func stop() { lp?.invalidate(); rep?.invalidate(); lp = nil; rep = nil }
    }
    private var tracks: [ObjectIdentifier: Track] = [:]

    override init(frame: CGRect) {
        super.init(frame: frame)
        isMultipleTouchEnabled = true
        clipsToBounds = false
        popup.isHidden = true
        addSubview(globeControl)
    }
    required init?(coder: NSCoder) { fatalError() }

    // MARK: Layout

    func reload() {
        metrics = fit ?? KBMetrics(width: bounds.width)
        keys = KeyboardLayout.keys(m: metrics, layer: layer_, top: top, globe: showGlobe, entry: entry)
        while caps.count < keys.count { let c = KeyCapView(); insertSubview(c, at: 0); caps.append(c) }
        for (i, c) in caps.enumerated() {
            if i < keys.count { c.isHidden = false; c.frame = keys[i].frame; paint(i, pressed: false) }
            else { c.isHidden = true }
        }
        if let g = keys.firstIndex(where: { $0.kind == .globe }) {
            globeControl.isHidden = false
            globeControl.frame = keys[g].frame.insetBy(dx: -metrics.gap / 2, dy: -metrics.gapV / 2)
            bringSubviewToFront(globeControl)
        } else { globeControl.isHidden = true }
        if popup.superview == nil { addSubview(popup) }
        bringSubviewToFront(popup)
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        if keys.isEmpty { reload() }
    }

    private var upper: Bool { shift != .off }

    func display(_ s: String) -> String { upper && layer_ == .letters ? s.uppercased() : s }

    private func paint(_ i: Int, pressed: Bool) {
        let k = keys[i], c = caps[i], p = palette
        let big = metrics.width >= 700
        c.labelOffsetY = 0
        switch k.kind {
        case .char(let s):
            let letter = layer_ == .letters
            c.labelOffsetY = letter && !upper ? -1.5 : 0
            c.configure(kind: k.kind, title: display(s), symbol: nil,
                        font: .systemFont(ofSize: letter ? (big ? 24 : 24.5) : 23, weight: .regular),
                        palette: p, pressed: false)
        case .shift:
            let sym = shift == .locked ? "capslock.fill" : shift == .on ? "shift.fill" : "shift"
            c.configure(kind: k.kind, title: nil, symbol: sym, symbolPoint: 19, symbolWeight: .medium, font: .systemFont(ofSize: 16), palette: p, pressed: pressed)
        case .delete:
            c.configure(kind: k.kind, title: nil, symbol: pressed ? "delete.left.fill" : "delete.left", symbolPoint: 19, symbolWeight: .regular, font: .systemFont(ofSize: 16), palette: p, pressed: pressed)
        case .space:
            c.configure(kind: k.kind, title: nil, symbol: nil, font: .systemFont(ofSize: 16), palette: p, pressed: pressed)
        case .ret:
            if let t = returnTitle {
                c.configure(kind: k.kind, title: t, symbol: nil, font: .systemFont(ofSize: 16.5, weight: .regular), palette: p, pressed: pressed, blue: returnBlue && !returnDimmed, dimmed: returnDimmed)
            } else {
                c.configure(kind: k.kind, title: nil, symbol: "return.left", symbolPoint: 19, symbolWeight: .regular, font: .systemFont(ofSize: 16), palette: p, pressed: pressed, dimmed: returnDimmed)
            }
        case .layer(let l):
            let t = l == .numbers ? (layer_ == .symbols ? "123" : "123") : l == .symbols ? "#+=" : "ABC"
            c.configure(kind: k.kind, title: t, symbol: nil, font: .systemFont(ofSize: 17.5, weight: .regular), palette: p, pressed: pressed)
        case .emoji:
            c.configure(kind: k.kind, title: nil, symbol: "face.smiling.inverse", symbolPoint: 22, symbolWeight: .regular, font: .systemFont(ofSize: 16), palette: p, pressed: pressed)
        case .clip:
            c.configure(kind: k.kind, title: nil, symbol: "doc.on.clipboard", symbolPoint: 19, symbolWeight: .regular, font: .systemFont(ofSize: 16), palette: p, pressed: pressed)
        case .globe:
            c.configure(kind: k.kind, title: nil, symbol: "globe", symbolPoint: 20, symbolWeight: .regular, font: .systemFont(ofSize: 16), palette: p, pressed: pressed)
        }
    }

    func repaint() { for i in keys.indices { paint(i, pressed: false) } }

    func setTrackpadLook(_ on: Bool) {
        UIView.animate(withDuration: 0.18) {
            for c in self.caps { c.label.alpha = on ? 0 : 1; c.icon.alpha = on ? 0 : 1 }
        }
    }

    /// Taps above the keys go to the suggestions bar underneath
    override func point(inside point: CGPoint, with event: UIEvent?) -> Bool {
        guard super.point(inside: point, with: event) else { return false }
        let hasBar = top > KBMetrics.topNoBar + 1
        return point.y >= top - metrics.gapV / 2 - (hasBar ? 0 : 12)
    }

    // MARK: Hit testing: nearest key in the row under the finger, gaps included

    private func keyIndex(at pt: CGPoint) -> Int? {
        guard !keys.isEmpty else { return nil }
        let rowH = metrics.keyH + metrics.gapV
        if pt.y < top - metrics.gapV / 2 - (top > KBMetrics.topNoBar ? 0 : 20) { return nil }
        let r = max(0, min(3, Int(floor((pt.y - top + metrics.gapV / 2) / rowH))))
        var best: Int?, bestD = CGFloat.greatestFiniteMagnitude
        for (i, k) in keys.enumerated() where k.row == r && k.kind != .globe {
            let d = pt.x < k.frame.minX ? k.frame.minX - pt.x : pt.x > k.frame.maxX ? pt.x - k.frame.maxX : 0
            if d < bestD { bestD = d; best = i }
        }
        return best
    }

    // MARK: Touches

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {
        for t in touches {
            guard let i = keyIndex(at: t.location(in: self)) else { continue }
            // A new finger lands while another is on a letter: type that letter now
            for (id, tr) in tracks where !tr.accent && !tr.trackpad {
                if case .char = keys[tr.key].kind { commit(tr); tr.stop(); tracks[id] = nil }
            }
            let tr = Track(key: i)
            tracks[ObjectIdentifier(t)] = tr
            begin(tr, touch: t)
        }
    }

    private func begin(_ tr: Track, touch: UITouch) {
        let k = keys[tr.key]
        delegate?.keysFeedback()
        switch k.kind {
        case .char(let s):
            showPopup(tr.key)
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
                    if tr.repCount % 2 == 0 { self.delegate?.keysFeedback() }
                }
            }
        case .space:
            paint(tr.key, pressed: true)
            tr.lastX = touch.location(in: self).x
            tr.lp = Timer.scheduledTimer(withTimeInterval: 0.42, repeats: false) { [weak self, weak tr] _ in
                guard let self, let tr else { return }
                tr.trackpad = true
                self.paint(tr.key, pressed: false)
                self.setTrackpadLook(true)
                self.delegate?.keysTrackpadActive(true)
                self.delegate?.keysFeedback()
            }
        case .shift:
            delegate?.keysShift()     // shift reacts on touch-down, like the system keyboard
            paint(tr.key, pressed: true)
        default:
            paint(tr.key, pressed: true)
        }
    }

    private func scheduleAccents(_ tr: Track, _ s: String) {
        tr.lp?.invalidate()
        guard let alts = KeyboardLayout.alternates[s] else { return }
        tr.lp = Timer.scheduledTimer(withTimeInterval: 0.42, repeats: false) { [weak self, weak tr] _ in
            guard let self, let tr else { return }
            self.popup.isHidden = true
            let opts = alts.map { self.display($0) }
            let a = AccentPickerView(options: opts, key: self.keys[tr.key].frame, in: self.bounds,
                                     cellWidth: max(30, self.metrics.kw), palette: self.palette)
            self.addSubview(a)
            self.accent = a
            tr.accent = true
            self.delegate?.keysFeedback()
        }
    }

    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent?) {
        for t in touches {
            guard let tr = tracks[ObjectIdentifier(t)] else { continue }
            let pt = t.location(in: self)
            if tr.accent, let a = accent {
                a.select(atX: pt.x, palette: palette)
            } else if tr.trackpad {
                let step: CGFloat = 8
                let n = Int((pt.x - tr.lastX) / step)
                if n != 0 { tr.lastX += CGFloat(n) * step; delegate?.keysTrackpad(n) }
            } else if case .char = keys[tr.key].kind, let j = keyIndex(at: pt), j != tr.key, case .char(let s) = keys[j].kind {
                tr.key = j
                showPopup(j)
                scheduleAccents(tr, s)
            }
        }
    }

    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent?) {
        for t in touches {
            guard let tr = tracks[ObjectIdentifier(t)] else { continue }
            tracks[ObjectIdentifier(t)] = nil
            tr.stop()
            commit(tr)
        }
    }

    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent?) {
        for t in touches {
            guard let tr = tracks[ObjectIdentifier(t)] else { continue }
            tracks[ObjectIdentifier(t)] = nil
            tr.stop()
            finishVisuals(tr)
        }
    }

    private func commit(_ tr: Track) {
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
        if !tracks.values.contains(where: { isChar($0.key) }) { popup.isHidden = true }
        if tr.key < keys.count { paint(tr.key, pressed: false) }
    }

    private func isChar(_ i: Int) -> Bool {
        guard i < keys.count else { return false }
        if case .char = keys[i].kind { return true }
        return false
    }

    private func showPopup(_ i: Int) {
        guard case .char(let s) = keys[i].kind else { return }
        popup.show(text: display(s), key: keys[i].frame, in: bounds, palette: palette)
        bringSubviewToFront(popup)
    }
}
