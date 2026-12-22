import UIKit
import UIKit.UIGestureRecognizerSubclass

/// One letter tap, in key units (see KeyGrid): where the finger landed, and that point after correcting for
/// where your thumbs usually land
struct KeyTap {
    var rawX: Double, rawY: Double
    var tap: Tap
}

protocol KeysViewDelegate: AnyObject {
    func keysChar(_ s: String, tap: KeyTap?)
    func keysDelete(count: Int)
    func keysSpace()
    func keysReturn()
    /// Shift reacts the moment it's touched; `chorded` on release: letters were typed while it was held (or it was slid onto one)
    func keysShiftDown()
    /// Shift was slid onto a letter: that letter is a capital
    func keysShiftOn()
    func keysShiftUp(chorded: Bool)
    func keysLayer(_ l: Layer)
    func keysEmoji()
    func keysClip()
    func keysGlobe()
    func keysHand(_ h: String)
    func keysTrackpad(_ steps: Int)
    func keysTrackpadLine(_ dir: Int)
    func keysTrackpadActive(_ on: Bool)
    func keysFeedback()
    /// A finished slide-to-type path, in key units. False if it isn't any word: then it was a tap
    func keysSwipe(_ path: [(x: Double, y: Double)]) -> Bool
    /// Chance of each letter coming next in the word being typed (nil at the start of a word)
    func keysLetterPriors() -> [Character: Double]?
    /// How likely a space is next: 1 = the word so far is finished, 0 = it can't end here, below 0 = one was just typed
    func keysSpaceChance() -> Double
}

/// Reads touches the moment the screen reports them. iOS holds touches near the screen edges back from normal views
/// while it checks for system swipes, but gesture recognizers get them at once.
private final class RawTouches: UIGestureRecognizer {
    weak var keys: KeysView?
    init(_ k: KeysView) {
        keys = k
        super.init(target: nil, action: nil)
        cancelsTouchesInView = false
        delaysTouchesBegan = false
        delaysTouchesEnded = false
    }
    override func touchesBegan(_ t: Set<UITouch>, with e: UIEvent) { log(t, "+"); keys?.down(t, raw: true) }
    override func touchesMoved(_ t: Set<UITouch>, with e: UIEvent) { keys?.move(t, e) }
    override func touchesEnded(_ t: Set<UITouch>, with e: UIEvent) { log(t, "-"); keys?.up(t, e) }
    override func touchesCancelled(_ t: Set<UITouch>, with e: UIEvent) { log(t, "x"); keys?.cancel(t) }
    private func log(_ t: Set<UITouch>, _ w: Character) { if let keys { t.forEach { TouchLog.add($0, in: keys, from: "r", w) } } }
    override func canPrevent(_ g: UIGestureRecognizer) -> Bool { false }
    override func canBePrevented(by g: UIGestureRecognizer) -> Bool { false }
}

/// The letter / number keys, handled the way the system keyboard handles them:
/// - a key types when your finger lifts, or the instant the next finger lands, in the order pressed (fast two-thumb typing)
/// - every point belongs to a key; a tap on a key is always that key, and only the thin line where two keys meet
///   is decided by which letter is likelier next (TapResolver)
/// - press and slide: to the right key, from shift to a letter (one capital), from 123 to a symbol (then back to letters)
/// - hold shift or 123 with one thumb and type with the other
/// - slide across letters to write a whole word
/// - hold: delete repeats then takes whole words, space moves the cursor, letters show accents,
///   123 shows the switch-keyboard button, emoji shows one-handed typing
final class KeysView: UIView {
    weak var delegate: KeysViewDelegate?

    // State set by the controller
    var palette = KBPalette.dark
    var layer_: Layer = .letters
    var shift: ShiftState = .off
    var lowercaseKeys = true
    var entry = false
    var field: FieldKind = .text
    var swipeOn = true
    var offsets: TouchOffsets?
    var top: CGFloat = KBMetrics.topNoBar
    var fit: KBMetrics?
    /// iOS insets third-party keyboards a few points from the screen edges; keys are laid out
    /// for the full screen width and shifted back by this much, so each lands where Apple's does
    var xShift: CGFloat = 0
    /// One-handed typing: "off", "left" or "right", and the empty strip beside the keys
    var hand = "off"
    var handStrip: CGRect = .zero
    var returnTitle: String? = nil
    var returnBlue = false
    var returnDimmed = false

    private(set) var keys: [KeyDef] = []
    private var caps: [KeyCapView] = []
    private var metrics = KBMetrics(width: 390)
    private let popup = KeyPopupView()
    private var accent: AccentPickerView?
    private let globePop = GlobePopup()
    private let chevron = UIImageView()
    private let trail = CAShapeLayer()

    private final class Track {
        var key: KeyDef
        /// When the finger touched the screen (not when we heard about it: they differ when the phone is busy)
        let start: TimeInterval
        var origin: CGPoint = .zero
        var last: CGPoint = .zero
        var tap: KeyTap?
        var lp: Timer?
        var rep: Timer?
        var repCount = 0
        var trackpad = false
        var padMoved = false
        var padCarry: CGFloat = 0
        var padLineY: CGFloat = 0
        var padTime: TimeInterval = 0
        var accent = false
        var hand = false
        var globe = false
        var done = false
        var end: TimeInterval?
        var held: TimeInterval { (end ?? CACurrentMediaTime()) - start }
        var slid = false                 // left the key it landed on
        var path: [CGPoint] = []
        var swipe = false
        var leftFast = false             // more than a key away within half a second: maybe a slide
        var length: CGFloat = 0          // how far the finger has travelled
        var stamp: TimeInterval = 0      // when it was last seen
        var speed: CGFloat = 0           // points a second, just now
        var jumped = false
        var landing: (key: KeyDef, tap: KeyTap?)?   // the key it came down on, whatever happened after
        var mod: KeyKind?                // started on shift or 123
        var modLayer: Layer?             // the layer to go back to
        var chorded = false              // another key was touched while it was held
        var typed = false                // ...and typed something before it was let go
        init(key: KeyDef, start: TimeInterval) { self.key = key; self.start = start }
        func stop() { lp?.invalidate(); rep?.invalidate(); lp = nil; rep = nil }
        var isMod: Bool { mod != nil }
    }
    private var tracks: [ObjectIdentifier: Track] = [:]
    /// Where and when space was last tapped, to tell a double tap from the next word's first letter
    private var lastSpace: (at: CGPoint, time: TimeInterval) = (.zero, 0)
    #if HARNESS
    static var lastPath = ""
    #endif

    override init(frame: CGRect) {
        super.init(frame: frame)
        isMultipleTouchEnabled = true
        isExclusiveTouch = false
        clipsToBounds = false
        popup.isHidden = true
        globePop.isHidden = true
        chevron.isHidden = true
        chevron.contentMode = .center
        trail.fillColor = nil
        trail.lineCap = .round
        trail.lineJoin = .round
        trail.lineWidth = 7
        trail.isHidden = true
        addSubview(chevron)
        addSubview(popup)
        addSubview(globePop)
        layer.addSublayer(trail)
        addGestureRecognizer(RawTouches(self))
    }
    required init?(coder: NSCoder) { fatalError() }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        undelaySystemTouches()
    }

    /// The system's own gesture gate on the keyboard window also holds touches back; tell it not to
    func undelaySystemTouches() {
        var v: UIView? = self
        while let cur = v {
            cur.gestureRecognizers?.forEach {
                if $0.delaysTouchesBegan { $0.delaysTouchesBegan = false }
                if $0.delaysTouchesEnded { $0.delaysTouchesEnded = false }
            }
            v = cur.superview
        }
    }

    // MARK: Layout

    func reload() {
        metrics = fit ?? KBMetrics(width: bounds.width)
        keys = KeyboardLayout.keys(m: metrics, layer: layer_, top: top, entry: entry, field: field)
        if xShift != 0 { for i in keys.indices { keys[i].frame.origin.x += xShift } }
        while caps.count < keys.count { let c = KeyCapView(); insertSubview(c, at: 0); caps.append(c) }
        for (i, c) in caps.enumerated() {
            if i < keys.count { c.isHidden = false; c.frame = keys[i].frame; paint(i, pressed: false) }
            else { c.isHidden = true }
        }
        chevron.isHidden = hand == "off"
        if hand != "off" {
            chevron.frame = handStrip
            chevron.image = UIImage(systemName: hand == "left" ? "chevron.compact.right" : "chevron.compact.left",
                                    withConfiguration: UIImage.SymbolConfiguration(pointSize: 30, weight: .regular))
            chevron.tintColor = palette.sub
        }
        bringSubviewToFront(popup)
        bringSubviewToFront(globePop)
        trail.zPosition = 10
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        if keys.isEmpty { reload() }
    }

    /// Taps above the keys go to the suggestions bar underneath
    override func point(inside point: CGPoint, with event: UIEvent?) -> Bool {
        guard super.point(inside: point, with: event) else { return false }
        if !globePop.isHidden && globePop.frame.contains(point) { return true }
        // A tap that lands a little above the top row still types the key below it
        let hasBar = top > KBMetrics.topNoBar + 1
        return point.y >= top - (hasBar ? 12 : 30)
    }

    private var upper: Bool { shift != .off }
    private func isLetter(_ s: String) -> Bool { s.count == 1 && s.first!.isLetter }

    func display(_ s: String) -> String { upper && layer_ == .letters && isLetter(s) ? s.uppercased() : s }
    private func capLabel(_ s: String) -> String { layer_ == .letters && isLetter(s) && (upper || !lowercaseKeys) ? s.uppercased() : s }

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
                        font: .systemFont(ofSize: (s.count > 1 ? 15 : letter ? 22.5 : 22) + d, weight: w),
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

    private func paint(_ k: KeyDef, pressed: Bool) {
        if let i = keys.firstIndex(where: { $0.kind == k.kind && $0.row == k.row }) { paint(i, pressed: pressed) }
    }

    func repaint() { for i in keys.indices {
            let k = keys[i]
            // Keys still held down stay lit
            let held = tracks.values.contains { !$0.done && $0.key.kind == k.kind && $0.key.row == k.row && !$0.trackpad }
            paint(i, pressed: held)
        } }

    func setTrackpadLook(_ on: Bool) {
        UIView.animate(withDuration: 0.15) {
            for c in self.caps { c.label.alpha = on ? 0 : 1; c.icon.alpha = on ? 0 : 1 }
        }
    }

    // MARK: Which key did the finger mean?

    /// A point on the letter grid, in key units (q's centre is 0, 0)
    private func grid(_ pt: CGPoint) -> (x: Double, y: Double) {
        let q = keys.first?.frame ?? .zero
        return (Double((pt.x - q.midX) / metrics.pitch), Double((pt.y - q.midY) / (metrics.keyH + metrics.gapV)))
    }

    /// Every point on the keyboard belongs to a key: there are no gaps
    private func resolve(_ pt: CGPoint) -> (key: KeyDef, tap: KeyTap?)? {
        guard !keys.isEmpty else { return nil }
        let rowH = metrics.keyH + metrics.gapV
        var r = max(0, min(3, Int(floor((pt.y - top + metrics.gapV / 2) / rowH))))
        // The gap above shift and delete belongs to the letters above it: a low tap on L must never delete
        if r == 2, let fn = keys.first(where: { ($0.kind == .delete || $0.kind == .shift) && pt.x >= $0.frame.minX - metrics.gap && pt.x <= $0.frame.maxX + metrics.margin }),
           pt.y < fn.frame.minY + 1 { r = 1 }
        // Space reaches up to the bottom edges of Z X C V B N M and takes the whole gap on either side
        if r >= 2, let sp = keys.first(where: { $0.kind == .space }) {
            let f = sp.frame
            let across = pt.x >= f.minX - metrics.gap * 0.95 && pt.x <= f.maxX + metrics.gap * 0.95
            if r == 3 && across && (layer_ != .letters || pt.y >= f.minY) { return (sp, nil) }
            if across && layer_ != .letters && pt.y > f.minY - metrics.gapV { return (sp, nil) }
            // Letters page: thumbs hit space high, often on the bottom of C V B N. What you've typed so far settles it:
            // after a finished word it's a space, in the middle of one it's the letter
            if across && layer_ == .letters && pt.y < f.minY {
                r = 2
                if spaceWins(pt) { return (sp, nil) }
            }
        }
        var best: KeyDef?, bestD = CGFloat.greatestFiniteMagnitude
        for k in keys where k.row == r {
            let d = pt.x < k.frame.minX ? k.frame.minX - pt.x : pt.x > k.frame.maxX ? pt.x - k.frame.maxX : 0
            let score = d * 1000 + abs(pt.x - k.frame.midX)
            if score < bestD { bestD = score; best = k }
        }
        guard let b = best else { return nil }
        guard layer_ == .letters, r < 3, case .char = b.kind else { return (b, nil) }
        var g = grid(pt)
        g.y = max(Double(r) - 0.5, min(Double(r) + 0.499, g.y))      // the row is already decided
        let c = offsets?.corrected(x: g.x, y: g.y) ?? g
        let ch = TapResolver.letter(x: c.x, y: c.y, priors: delegate?.keysLetterPriors())
        let tap = KeyTap(rawX: g.x, rawY: g.y, tap: Tap(x: c.x, y: c.y, typed: ch))
        let k = keys.first { $0.kind == .char(String(ch)) } ?? b
        return (k, tap)
    }

    /// Between the bottom letters and the space bar: which one was meant?
    private func spaceWins(_ pt: CGPoint) -> Bool {
        let g = grid(pt)
        guard g.y > 2.16 else { return false }                  // on the letter itself
        var end = delegate?.keysSpaceChance() ?? 0.5
        if end < 0 {        // straight after a space: only a second tap on the same spot is another one
            let same = CACurrentMediaTime() - lastSpace.time < 0.4 && hypot(pt.x - lastSpace.at.x, pt.y - lastSpace.at.y) < metrics.pitch * 0.45
            end = same ? 0.3 : 0.0001
        }
        let priors = delegate?.keysLetterPriors()
        var letter = -Double.infinity
        for ch in KeyGrid.rows[2] {
            guard let c = KeyGrid.center(ch) else { continue }
            let dx = g.x - c.x, dy = g.y - c.y
            let p = max(0.002, (priors?[ch] ?? 0.04) * (1 - end))
            letter = max(letter, -(dx * dx + dy * dy) / 0.135 + log(p))
        }
        let dy = max(0, 2.68 - g.y)
        let space = -(dy * dy) / 0.135 + log(max(0.0001, end))
        return space > letter
    }

    // MARK: Touches

    /// How many key presses iOS cancelled mid-tap that were typed anyway (shown in the keyboard's settings)
    static var recovered = 0
    static var pressed = 0

    // Touches arrive through RawTouches. These are the fallback for any it doesn't get.
    private var rawSeen = Set<ObjectIdentifier>()
    override func touchesBegan(_ t: Set<UITouch>, with e: UIEvent?) {
        t.forEach { TouchLog.add($0, in: self, from: "v", "+") }
        let late = t.filter { !rawSeen.contains(ObjectIdentifier($0)) }
        if !late.isEmpty { down(late, raw: false) }
    }
    override func touchesMoved(_ t: Set<UITouch>, with e: UIEvent?) {
        let mine = t.filter { !rawSeen.contains(ObjectIdentifier($0)) }
        if !mine.isEmpty { move(mine, e) }
    }
    override func touchesEnded(_ t: Set<UITouch>, with e: UIEvent?) {
        t.forEach { TouchLog.add($0, in: self, from: "v", "-") }
        let mine = t.filter { rawSeen.remove(ObjectIdentifier($0)) == nil }
        if !mine.isEmpty { up(mine, e) }
    }
    override func touchesCancelled(_ t: Set<UITouch>, with e: UIEvent?) {
        t.forEach { TouchLog.add($0, in: self, from: "v", "x") }
        // The view's copy of a touch can be cancelled while the finger is still down and still being read above
        let mine = t.filter { !rawSeen.contains(ObjectIdentifier($0)) }
        if !mine.isEmpty { cancel(mine) }
    }

    fileprivate func down(_ touches: Set<UITouch>, raw: Bool) {
        // Forget any press that never got an end (iOS can drop one), so it can't type later by surprise
        let now = CACurrentMediaTime()
        for (id, tr) in tracks where now - tr.start > 3 && !tr.trackpad && !tr.accent && !tr.hand && !tr.globe && !tr.isMod && tr.rep == nil && !tr.swipe {
            tr.stop(); tracks[id] = nil
        }
        // Two fingers in the same instant: in the order they landed, left to right on ties
        let ordered = touches.sorted { $0.timestamp != $1.timestamp ? $0.timestamp < $1.timestamp : $0.location(in: self).x < $1.location(in: self).x }
        for t in ordered {
            let id = ObjectIdentifier(t)
            if raw { rawSeen.insert(id) }
            let pt = t.location(in: self)
            if !globePop.isHidden {
                if globePop.frame.contains(pt) { globePop.isHidden = true; delegate?.keysGlobe(); continue }
                globePop.isHidden = true
            }
            if hand != "off" && handStrip.insetBy(dx: 10, dy: 0).contains(pt) { delegate?.keysHand("off"); continue }
            if tracks.values.contains(where: { $0.trackpad }) { continue }      // moving the cursor: other fingers do nothing
            // Another finger lands: type everything still held, oldest first
            for tr in tracks.values.filter({ !$0.done && !$0.isMod && !$0.globe && Self.rollsOver($0.key.kind) }).sorted(by: { $0.start < $1.start }) {
                tr.stop()
                commit(tr)
                tr.done = true
            }
            guard let hit = resolve(pt) else { continue }
            for tr in tracks.values where tr.isMod && !tr.done { tr.chorded = true; tr.lp?.invalidate(); globePop.isHidden = true }
            let tr = Track(key: hit.key, start: t.timestamp)
            tr.tap = hit.tap
            tr.origin = pt
            tr.last = pt
            tr.path = [pt]
            tr.stamp = t.timestamp
            tr.landing = hit
            tracks[id] = tr
            Self.pressed += 1
            begin(tr)
        }
    }

    private static func rollsOver(_ k: KeyKind) -> Bool {
        switch k { case .char, .space, .ret: return true; default: return false }
    }

    private func after(_ s: TimeInterval, _ tr: Track, _ f: @escaping (KeysView, Track) -> Void) -> Timer {
        let t = Timer(timeInterval: s, repeats: false) { [weak self, weak tr] _ in
            // If the phone was busy, the finger may already be up and that news still in the queue: let it in first
            DispatchQueue.main.async {
                guard let self, let tr, !tr.done, tr.lp != nil, self.tracks.values.contains(where: { $0 === tr }) else { return }
                f(self, tr)
            }
        }
        RunLoop.main.add(t, forMode: .common)
        return t
    }

    private func begin(_ tr: Track) {
        let k = tr.key
        switch k.kind {
        case .char(let s):
            press(tr)
            scheduleAccents(tr, s)
        case .delete:
            paint(k, pressed: true)
            delegate?.keysDelete(count: 0)
            // Half a second, then ten a second, then whole words
            tr.lp = after(0.5, tr) { v, tr in
                let r = Timer(timeInterval: 0.1, repeats: true) { [weak v, weak tr] _ in
                    guard let v, let tr else { return }
                    tr.repCount += 1
                    if tr.repCount <= 20 || tr.repCount % 3 == 0 { v.delegate?.keysDelete(count: tr.repCount) }
                }
                RunLoop.main.add(r, forMode: .common)
                tr.rep = r
            }
        case .space:
            lastSpace = (tr.origin, tr.start)
            paint(k, pressed: true)
            tr.lp = after(0.4, tr) { v, tr in
                tr.trackpad = true
                tr.padTime = CACurrentMediaTime()
                tr.padLineY = tr.last.y
                v.paint(tr.key, pressed: false)
                v.setTrackpadLook(true)
                v.delegate?.keysTrackpadActive(true)
            }
        case .shift:
            tr.mod = .shift
            delegate?.keysShiftDown()
            paint(k, pressed: true)
        case .layer(let l):
            // The new keys show the moment 123 is touched, so you can slide straight to a symbol
            tr.mod = k.kind
            tr.modLayer = layer_
            let fromLetters = layer_ == .letters
            delegate?.keysLayer(l)
            if let same = keys.first(where: { $0.frame == k.frame }) { tr.key = same }
            paint(tr.key, pressed: true)
            if k.row == 3 && fromLetters {
                tr.lp = after(0.5, tr) { v, tr in
                    guard !tr.chorded, !tr.slid else { return }
                    tr.globe = true
                    v.globePop.show(above: tr.key.frame, palette: v.palette)
                    v.bringSubviewToFront(v.globePop)
                }
            }
        case .emoji:
            paint(k, pressed: true)
            if metrics.width < 700 {
                tr.lp = after(0.5, tr) { v, tr in
                    v.pick(tr, ["Left", "Full", "Right"], cell: 58, font: 16, start: v.hand == "left" ? 0 : v.hand == "right" ? 2 : 1)
                    tr.hand = true
                }
            }
        default:
            paint(k, pressed: true)
        }
        delegate?.keysFeedback()
    }

    private func press(_ tr: Track) {
        if palette.popups { showPopup(tr.key) } else { paint(tr.key, pressed: true) }
    }

    private func pick(_ tr: Track, _ options: [String], cell: CGFloat, font: CGFloat, start: Int?) {
        popup.isHidden = true
        accent?.removeFromSuperview()
        let a = AccentPickerView(options: options, key: tr.key.frame, in: bounds, cellWidth: cell, palette: palette, fontSize: font, start: start)
        addSubview(a)
        accent = a
    }

    /// Hold a letter: the letter itself (already chosen, so holding a little long still types it) and its accents
    private func scheduleAccents(_ tr: Track, _ s: String) {
        tr.lp?.invalidate()
        guard let alts = KeyboardLayout.alternates[s] else { tr.lp = nil; return }
        tr.lp = after(0.5, tr) { v, tr in
            // A thumb that has moved off is on its way to the next key, not asking for accents
            guard !tr.swipe, tr.slid || hypot(tr.last.x - tr.origin.x, tr.last.y - tr.origin.y) < v.metrics.pitch * 0.4 else { return }
            // The letter sits over its own key: on the right half of the keyboard the list runs leftwards
            let k = tr.key.frame, cell = max(s.count > 1 ? 52 : 30, v.metrics.kw)
            let right = k.minX + CGFloat(alts.count + 1) * cell + 14 > v.bounds.width
            let opts = (right ? Array(alts.reversed()) + [s] : [s] + alts).map { v.display($0) }
            v.pick(tr, opts, cell: cell, font: s.count > 1 ? 17 : 26, start: right ? opts.count - 1 : 0)
            tr.accent = true
        }
    }

    fileprivate func move(_ touches: Set<UITouch>, _ event: UIEvent?) {
        for t in touches {
            guard let tr = tracks[ObjectIdentifier(t)], !tr.done else { continue }
            let pt = t.location(in: self)
            let now = t.timestamp
            defer { tr.last = pt }
            if tr.accent || tr.hand, let a = accent { a.select(atX: pt.x, palette: palette); continue }
            if tr.globe { globePop.highlight(globePop.frame.insetBy(dx: -10, dy: -10).contains(pt)); continue }
            if tr.trackpad { pad(tr, pt, now); continue }
            if tr.swipe {
                for c in event?.coalescedTouches(for: t) ?? [t] { tr.path.append(c.location(in: self)) }
                drawTrail(tr)
                continue
            }
            let moved = hypot(pt.x - tr.origin.x, pt.y - tr.origin.y)
            switch tr.key.kind {
            case _ where tr.isMod:
                // From shift or 123 onto a key: that key lights up and types when you lift
                guard moved > metrics.pitch * 0.5, let hit = resolve(pt), case .char(let s) = hit.key.kind else {
                    if tr.slid, let hit = resolve(pt), hit.key.kind != tr.key.kind { release(tr); tr.key = hit.key; popup.isHidden = true }
                    continue
                }
                if hit.key.kind == tr.key.kind { continue }
                release(tr)
                // Sliding off shift always means a capital, even if it was already on when touched
                if case .shift = tr.mod, !tr.slid, shift == .off { delegate?.keysShiftOn() }
                tr.slid = true
                tr.key = hit.key
                tr.tap = hit.tap
                press(tr)
                scheduleAccents(tr, s)
            case .char:
                follow(tr, t, event)
                if tr.jumped { split(tr, t); continue }
                if isSlide(tr, now) && !tracks.values.contains(where: { $0 !== tr && !$0.done }) {
                    tr.swipe = true
                    tr.lp?.invalidate()
                    release(tr)
                    popup.isHidden = true
                    drawTrail(tr)
                    continue
                }
                // A thumb rolling as it lifts keeps the key it landed on; a slower slide moves to the key under it
                // (fast typing pulls the thumb toward its next key before it's off the glass, which isn't a slide at all)
                guard moved > metrics.pitch * 0.6, now - tr.start > 0.25, tr.speed < 350, !tr.leftFast || now - tr.start > 0.7, let hit = resolve(pt),
                      case .char(let s) = hit.key.kind, hit.key.kind != tr.key.kind else { continue }
                release(tr)
                tr.slid = true
                tr.key = hit.key
                tr.tap = hit.tap
                press(tr)
                scheduleAccents(tr, s)
            default: break
            }
        }
    }

    /// Adds everything the screen saw since the last update. When the phone is busy several moves arrive as one,
    /// so whether this is a slide is judged from each of them, by when it really happened.
    private func follow(_ tr: Track, _ t: UITouch, _ event: UIEvent?) {
        for c in event?.coalescedTouches(for: t) ?? [t] {
            let p = c.location(in: self)
            let l = tr.path.last ?? p, step = hypot(p.x - l.x, p.y - l.y), dt = c.timestamp - tr.stamp
            // No thumb covers a whole key between two readings: one finger lifted as the other landed and iOS joined them up
            if dt < 0.02, step > max(metrics.pitch * 1.3, 58) { tr.jumped = true; return }
            tr.length += step
            if dt > 0 { tr.speed = step / CGFloat(dt); tr.stamp = c.timestamp }
            tr.path.append(p)
            if !tr.leftFast, c.timestamp - tr.start < 0.5, hypot(p.x - tr.origin.x, p.y - tr.origin.y) > min(metrics.pitch * 1.25, 72) { tr.leftFast = true }
        }
    }

    /// Slide to type, or just a thumb leaving in a hurry? A slide takes its time and crosses several keys;
    /// a tap that drags is over in a tenth of a second. Right after other taps it has to be unmistakable.
    private func isSlide(_ tr: Track, _ now: TimeInterval) -> Bool {
        guard swipeOn, layer_ == .letters, tr.key.row < 3, tr.tap != nil, !tr.accent, !tr.slid, tr.leftFast else { return false }
        let t = now - tr.start, l = tr.length / metrics.pitch
        if l > 5 { return true }         // no tap drags across five keys
        return tr.start - lastTap < 0.6 ? t > 0.32 && l > 3 : t > 0.2 && l > 2
    }
    /// When the last letter or space was typed by tapping
    private var lastTap: TimeInterval = 0

    /// Two presses iOS reported as one finger: type the first, start the second where the finger really is
    private func split(_ tr: Track, _ t: UITouch) {
        tr.stop()
        commit(tr)
        tr.done = true
        guard let hit = resolve(t.location(in: self)) else { return }
        TouchLog.note("split")
        let n = Track(key: hit.key, start: t.timestamp)
        n.tap = hit.tap; n.landing = hit
        n.origin = t.location(in: self); n.last = n.origin; n.path = [n.origin]; n.stamp = t.timestamp
        tracks[ObjectIdentifier(t)] = n
        Self.pressed += 1
        begin(n)
    }

    /// Cursor movement: precise when slow, faster the quicker you move
    private func pad(_ tr: Track, _ pt: CGPoint, _ now: TimeInterval) {
        let dx = pt.x - tr.last.x, dt = max(0.004, now - tr.padTime)
        tr.padTime = now
        let speed = abs(dx) / CGFloat(dt)                                 // points a second
        let perChar = max(3.2, 9 - speed / 90)
        tr.padCarry += dx / perChar
        let n = Int(tr.padCarry)
        if n != 0 { tr.padCarry -= CGFloat(n); tr.padMoved = true; delegate?.keysTrackpad(n) }
        let lines = Int((pt.y - tr.padLineY) / 22)
        if lines != 0 {
            tr.padLineY += CGFloat(lines) * 22
            tr.padMoved = true
            for _ in 0..<abs(lines) { delegate?.keysTrackpadLine(lines > 0 ? 1 : -1) }
        }
    }

    fileprivate func up(_ touches: Set<UITouch>, _ event: UIEvent?) {
        for t in touches.sorted(by: { $0.timestamp < $1.timestamp }) {
            guard let tr = tracks.removeValue(forKey: ObjectIdentifier(t)) else { continue }
            tr.stop()
            if tr.done { continue }
            let pt = t.location(in: self)
            tr.end = t.timestamp
            if tr.isMod { endMod(tr); continue }
            if tr.swipe {
                follow(tr, t, event)
                endSwipe(tr)
                finish(tr)
                continue
            }
            if case .char = tr.key.kind { follow(tr, t, event) }
            #if HARNESS
            Self.lastPath += " tap(\(tr.path.count) pts, \(String(format: "%.2f", tr.held))s)"
            #endif
            if case .char = tr.key.kind, isSlide(tr, t.timestamp),
               !tracks.values.contains(where: { !$0.done }) {
                endSwipe(tr)
                finish(tr)
                continue
            }
            // Return, emoji and paste can be called off by sliding away
            switch tr.key.kind {
            case .ret, .emoji, .clip:
                if !tr.hand && tr.held > 0.25 && !tr.key.frame.insetBy(dx: -22, dy: -22).contains(pt) { finish(tr); continue }
            default: break
            }
            commit(tr)
        }
    }

    /// iOS sometimes cancels a touch partway. A quick tap that gets cancelled is still a key press, so it's typed.
    fileprivate func cancel(_ touches: Set<UITouch>) {
        for t in touches {
            guard let tr = tracks.removeValue(forKey: ObjectIdentifier(t)) else { continue }
            tr.stop()
            if tr.isMod { if !tr.done { endMod(tr) }; continue }
            if !tr.done && !tr.accent && !tr.hand && !tr.trackpad && !tr.swipe && Self.rollsOver(tr.key.kind)
                && t.timestamp - tr.start < 0.6 {
                Self.recovered += 1
                commit(tr)
            } else {
                if tr.swipe { endSwipe(tr) }
                finish(tr)
            }
        }
    }

    /// Lifting off shift or 123
    private func endMod(_ tr: Track) {
        if tr.globe {
            if globePop.isHighlighted { globePop.isHidden = true; delegate?.keysGlobe() }
            release(tr)
            if let l = tr.modLayer { delegate?.keysLayer(l) }      // holding for the button isn't asking for numbers
            return
        }
        if tr.slid, case .char = tr.key.kind { commit(tr); tr.typed = true } else { release(tr) }
        if case .shift = tr.mod { delegate?.keysShiftUp(chorded: tr.typed) }
        else if tr.typed, let l = tr.modLayer, l == .letters { delegate?.keysLayer(l) }
    }

    private func commit(_ tr: Track) {
        if tr.swipe { endSwipe(tr); return }
        lastTap = tr.end ?? CACurrentMediaTime()
        switch tr.key.kind {
        case .char(let s):
            if tr.accent, let a = accent { delegate?.keysChar(a.choice, tap: a.choice.lowercased() == s ? tr.tap : nil) }
            else { TouchLog.note(display(s)); delegate?.keysChar(display(s), tap: tr.tap) }
            for m in tracks.values where m.isMod && m !== tr { m.typed = true }
        // Held a little too long without moving the cursor is still a space
        case .space: if !tr.trackpad || (!tr.padMoved && tr.held < 0.7) { TouchLog.note("space"); delegate?.keysSpace() }
        case .ret: delegate?.keysReturn()
        case .emoji:
            if tr.hand, let a = accent { finish(tr); delegate?.keysHand(["left", "off", "right"][a.selected]); return }
            finish(tr); delegate?.keysEmoji(); return
        case .clip: finish(tr); delegate?.keysClip(); return
        default: break
        }
        finish(tr)
    }

    private func finish(_ tr: Track) {
        if tr.accent || tr.hand { accent?.removeFromSuperview(); accent = nil }
        if tr.trackpad { setTrackpadLook(false); delegate?.keysTrackpadActive(false) }
        release(tr)
    }

    /// Un-presses a key on screen
    private func release(_ tr: Track) {
        if !tracks.values.contains(where: { $0 !== tr && !$0.done && !$0.swipe && isChar($0.key) }) { popup.isHidden = true }
        paint(tr.key, pressed: false)
    }

    private func isChar(_ k: KeyDef) -> Bool { if case .char = k.kind { return true }; return false }

    private func showPopup(_ k: KeyDef) {
        guard case .char(let s) = k.kind else { return }
        popup.show(text: capLabel(s), key: k.frame, in: bounds, palette: palette)
        bringSubviewToFront(popup)
    }

    // MARK: Slide to type

    private func endSwipe(_ tr: Track) {
        hideTrail()
        tr.done = true
        let pts = tr.path.map { grid($0) }
        #if HARNESS
        Self.lastPath += " [\(tr.path.count)] " + pts.map { String(format: "%.1f,%.1f", $0.x, $0.y) }.joined(separator: " ")
        #endif
        // Whatever happens, a press types something: if it wasn't a word (or was cut short by the next tap), it was a tap
        let quick = (tr.end ?? CACurrentMediaTime()) - tr.start < 0.32 && tr.length < metrics.pitch * 3 && tr.start - lastTap < 0.6
        if !quick, delegate?.keysSwipe(pts) == true { TouchLog.note("slide"); return }
        tr.swipe = false
        if let l = tr.landing { tr.key = l.key; tr.tap = l.tap }
        commit(tr)
    }

    private func drawTrail(_ tr: Track) {
        let pts = tr.path.suffix(28)
        guard let f = pts.first else { return }
        let p = UIBezierPath()
        p.move(to: f)
        for q in pts.dropFirst() { p.addLine(to: q) }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        trail.strokeColor = palette.blue.withAlphaComponent(0.75).cgColor
        trail.path = p.cgPath
        trail.opacity = 1
        trail.isHidden = false
        CATransaction.commit()
    }
    private func hideTrail() { trail.isHidden = true; trail.path = nil }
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
