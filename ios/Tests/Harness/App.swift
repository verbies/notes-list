import UIKit

/// A text view that uses the real keyboard as its keyboard, so tests can type on it
final class Field: UITextView {
    let kb = KeyboardViewController()
    override var inputViewController: UIInputViewController? {
        // On a phone iOS sizes the keyboard to the screen; here the test app has to
        kb.view.autoresizingMask = []
        if let w = window?.bounds.width, kb.view.window == nil { kb.view.frame.size.width = w }
        return kb
    }
}

/// A text view that asks iOS for the installed keyboard extension
final class RealField: UITextView {
    override var textInputMode: UITextInputMode? {
        UITextInputMode.activeInputModes.first { ("\($0.value(forKey: "identifier") ?? "")").contains("kbtest") } ?? super.textInputMode
    }
    override var textInputContextIdentifier: String? { "real" }
}

/// Counts touches and does nothing else, to check the test robot itself
final class Control: UIView {
    var count = 0
    override init(frame: CGRect) { super.init(frame: frame); isMultipleTouchEnabled = true; backgroundColor = .darkGray }
    required init?(coder: NSCoder) { fatalError() }
    override func touchesBegan(_ t: Set<UITouch>, with e: UIEvent?) { count += t.count; t.forEach { TouchLog.add($0, in: self, from: "v", "+") } }
    override func touchesEnded(_ t: Set<UITouch>, with e: UIEvent?) { t.forEach { TouchLog.add($0, in: self, from: "v", "-") } }
    override func touchesCancelled(_ t: Set<UITouch>, with e: UIEvent?) { t.forEach { TouchLog.add($0, in: self, from: "v", "x") } }
}

/// Touches made inside the app, for overlapping fingers
final class FakeTouch: UITouch {
    var p: CGPoint, time: TimeInterval
    init(_ p: CGPoint, _ t: TimeInterval) { self.p = p; time = t; super.init() }
    override func location(in v: UIView?) -> CGPoint { p }
    override var timestamp: TimeInterval { time }
}

/// Types text with overlapping fingers: TYPE, EVERY and HOLD come from the test
final class Typist {
    let keys: KeysView
    var seed: UInt64 = 99
    init(_ k: KeysView) { keys = k }
    func rnd() -> Double { seed = seed &* 6364136223846793005 &+ 1442695040888963407; return Double(seed >> 33) / Double(1 << 31) }
    func gauss() -> Double { sqrt(-2 * log(max(1e-9, rnd()))) * cos(2 * .pi * rnd()) }
    /// Slides through each word's letters, 120 points a second like a real screen
    func slide(_ words: [String], done: @escaping () -> Void) {
        var t = 0.2
        for w in words {
            var pts: [CGPoint] = []
            for ch in w {
                guard let k = keys.keys.first(where: { $0.kind == .char(String(ch)) }) else { continue }
                let q = CGPoint(x: k.frame.midX + gauss() * 5, y: k.frame.midY + gauss() * 6)
                if let p = pts.last {
                    let n = max(1, Int(hypot(q.x - p.x, q.y - p.y) / 9))
                    for i in 1...n { pts.append(CGPoint(x: p.x + (q.x - p.x) * CGFloat(i) / CGFloat(n), y: p.y + (q.y - p.y) * CGFloat(i) / CGFloat(n))) }
                } else { pts.append(q) }
            }
            let touch = FakeTouch(pts[0], 0)
            for (i, p) in pts.enumerated() {
                DispatchQueue.main.asyncAfter(deadline: .now() + t) { [self] in
                    touch.p = p; touch.time = CACurrentMediaTime()
                    if i == 0 { keys.touchesBegan([touch], with: nil) } else { keys.touchesMoved([touch], with: nil) }
                    if i == pts.count - 1 { keys.touchesEnded([touch], with: nil) }
                }
                t += 0.0083
            }
            t += 0.25
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + t + 0.5, execute: done)
    }

    /// Fast thumbs, copied from a recording: short presses, the thumb already moving to its next key as it lifts,
    /// space hit high (between the space bar and the bottom letters), and the two thumbs overlapping
    func skid(_ s: String, every: Double, done: @escaping () -> Void) {
        func at(_ ch: Character) -> CGPoint {
            let kind: KeyKind = ch == " " ? .space : .char(String(ch))
            guard let k = keys.keys.first(where: { $0.kind == kind }) else { return .zero }
            return CGPoint(x: ch == " " ? k.frame.minX + k.frame.width * 0.62 : k.frame.midX, y: k.frame.midY)
        }
        let left = Set("qwertasdfgzxcv"), w = keys.keys[1].frame.minX - keys.keys[0].frame.minX
        let cs = Array(s)
        var t = 0.2
        for (i, ch) in cs.enumerated() {
            var p = at(ch)
            p.x += gauss() * 0.14 * w
            p.y += ch == " " ? -56 * (0.42 + gauss() * 0.1) : gauss() * 0.12 * 56
            // where this thumb goes next
            let mine = left.contains(ch)
            let nxt = cs[(i + 1)...].first { left.contains($0) == mine }.map(at) ?? p
            let d = hypot(nxt.x - p.x, nxt.y - p.y), go = d < 1 ? 0 : min(d * 0.8, w * (0.4 + rnd() * 1.8))
            let hold = 0.06 + rnd() * 0.06, n = max(3, Int(hold / 0.0083)), start = t
            let touch = FakeTouch(p, 0)
            for k in 0...n {
                DispatchQueue.main.asyncAfter(deadline: .now() + start + hold * Double(k) / Double(n)) { [self] in
                    let f = max(0, Double(k) / Double(n) - 0.45) / 0.55
                    touch.time = CACurrentMediaTime()
                    touch.p = CGPoint(x: p.x + (d < 1 ? 0 : (nxt.x - p.x) / d) * go * f * f, y: p.y + (d < 1 ? 0 : (nxt.y - p.y) / d) * go * f * f)
                    if k == 0 { keys.touchesBegan([touch], with: nil) }
                    else if k < n { keys.touchesMoved([touch], with: nil) }
                    else { keys.touchesEnded([touch], with: nil) }
                }
            }
            t += every * (0.75 + rnd() * 0.5)
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + t + 1, execute: done)
    }

    func run(_ s: String, every: Double, hold: Double, scatter: Double, done: @escaping () -> Void) {
        var t = 0.2
        for ch in s {
            let every = every * (0.75 + rnd() * 0.5), hold = hold * (0.75 + rnd() * 0.5)
            let gx = gauss() * scatter, gy = gauss() * scatter, start = t
            DispatchQueue.main.asyncAfter(deadline: .now() + start) { [self] in
                let kind: KeyKind = ch == " " ? .space : .char(String(ch))
                guard let k = keys.keys.first(where: { $0.kind == kind }) else { return }
                let w = keys.keys[1].frame.minX - keys.keys[0].frame.minX
                let p = CGPoint(x: k.frame.midX + gx * w, y: k.frame.midY + (ch == " " ? 0 : gy * 56))
                let touch = FakeTouch(p, CACurrentMediaTime())
                keys.touchesBegan([touch], with: nil)
                DispatchQueue.main.asyncAfter(deadline: .now() + hold) { [self] in
                    touch.time = CACurrentMediaTime()
                    keys.touchesEnded([touch], with: nil)
                }
            }
            t += every
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + t + hold + 0.5, execute: done)
    }
}

final class Root: UIViewController {
    let field = Field(), map = UILabel(), logLabel = UILabel(), control = Control()
    let real = RealField()
    var typist: Typist?
    override func viewDidLoad() {
        super.viewDidLoad()
        overrideUserInterfaceStyle = .dark
        view.backgroundColor = .black
        field.frame = CGRect(x: 16, y: 90, width: view.bounds.width - 32, height: 180)
        field.autoresizingMask = .flexibleWidth
        field.font = .systemFont(ofSize: 17)
        field.accessibilityIdentifier = "field"
        view.addSubview(field)
        map.frame = CGRect(x: 0, y: 60, width: 20, height: 20)
        map.isAccessibilityElement = true
        map.accessibilityIdentifier = "map"
        view.addSubview(map)
        logLabel.frame = CGRect(x: 30, y: 60, width: 20, height: 20)
        logLabel.isAccessibilityElement = true
        logLabel.accessibilityIdentifier = "log"
        view.addSubview(logLabel)
        control.frame = CGRect(x: 100, y: 290, width: 200, height: 90)
        view.addSubview(control)
        Timer.scheduledTimer(withTimeInterval: 0.1, repeats: true) { [weak self] _ in self?.publish() }
    }
    override func viewDidAppear(_ a: Bool) { super.viewDidAppear(a)
        let env = ProcessInfo.processInfo.environment
        if let v = env["REAL"] {
            real.frame = field.frame; real.font = field.font; real.autocorrectionType = .no
            real.returnKeyType = UIReturnKeyType(rawValue: Int(v) ?? 0) ?? .default
            field.isHidden = true
            view.addSubview(real)
            NotificationCenter.default.addObserver(forName: UIResponder.keyboardDidShowNotification, object: nil, queue: .main) { [weak self] n in
                if let f = n.userInfo?[UIResponder.keyboardFrameEndUserInfoKey] as? CGRect { self?.logLabel.accessibilityLabel = "\(f.minX) \(f.minY) \(f.width) \(f.height)" }
            }
            real.becomeFirstResponder()
            return
        }
        field.becomeFirstResponder()
        guard let text = env["TYPE"] else { return }
        wait(text, Double(env["EVERY"] ?? "") ?? 0.1, Double(env["HOLD"] ?? "") ?? 0.1, Double(env["SCATTER"] ?? "") ?? 0)
    }
    private func wait(_ text: String, _ e: Double, _ h: Double, _ s: Double) {
        guard WordModel.shared.ready, let k = keysView(in: field.kb.view), k.window != nil, !k.keys.isEmpty else {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { self.wait(text, e, h, s) }; return
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 1) {
            self.typist = Typist(k)
            if h < 0 { self.typist?.seed = UInt64(-h); self.typist?.skid(text, every: e) { self.finished = true }; return }
            if e == 0 { self.typist?.slide(text.split(separator: " ").map(String.init)) { self.finished = true }; return }
            self.typist?.run(text, every: e, hold: h, scatter: s) { self.finished = true }
        }
    }
    private var finished = false

    /// Where every key is on screen right now
    private func publish() {
        if real.superview != nil {
            map.accessibilityLabel = real.text
            map.accessibilityValue = UITextInputMode.activeInputModes.map { "\($0.value(forKey: "identifier") ?? "")" }.joined(separator: " ")
            return
        }
        guard let k = keysView(in: field.kb.view) else { return }
        var m: [String: [Double]] = [:]
        for d in k.keys {
            let f = k.convert(d.frame, to: nil)
            let name: String
            switch d.kind {
            case .char(let s): name = s
            case .shift: name = "shift"; case .delete: name = "delete"; case .space: name = "space"; case .ret: name = "return"
            case .layer: name = d.row == 3 ? "mode" : "more"; case .emoji: name = "emoji"; case .clip: name = "clip"
            }
            m[name] = [f.midX, f.midY, f.width, f.height]
        }
        m["pressed"] = [Double(KeysView.pressed), Double(KeysView.recovered), WordModel.shared.ready ? 1 : 0]
        if let j = try? JSONSerialization.data(withJSONObject: m) { map.accessibilityValue = String(decoding: j, as: UTF8.self) }
        map.accessibilityLabel = field.text
        logLabel.accessibilityLabel = "control \(control.count) \(control.count > 0 || finished ? TouchLog.text() : "")\(KeysView.lastPath)\(finished ? " finished" : "")"
    }
    private func keysView(in v: UIView) -> KeysView? { (v as? KeysView) ?? v.subviews.lazy.compactMap { self.keysView(in: $0) }.first }
}

@main final class AppDelegate: UIResponder, UIApplicationDelegate {
    func application(_ a: UIApplication, configurationForConnecting s: UISceneSession, options: UIScene.ConnectionOptions) -> UISceneConfiguration {
        let c = UISceneConfiguration(name: nil, sessionRole: s.role); c.delegateClass = Scene.self; return c
    }
}
final class Scene: UIResponder, UIWindowSceneDelegate {
    var window: UIWindow?
    func scene(_ s: UIScene, willConnectTo: UISceneSession, options: UIScene.ConnectionOptions) {
        guard let ws = s as? UIWindowScene else { return }
        UserDefaults.standard.removePersistentDomain(forName: Bundle.main.bundleIdentifier!)
        window = UIWindow(windowScene: ws); window?.rootViewController = Root(); window?.makeKeyAndVisible()
    }
}
