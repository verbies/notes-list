import UIKit

/// A text view that uses the real keyboard as its keyboard, so tests can type on it
final class Field: UITextView {
    let kb = KeyboardViewController()
    override var inputViewController: UIInputViewController? { kb }
}

final class Root: UIViewController {
    let field = Field(), map = UILabel(), logLabel = UILabel()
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
        Timer.scheduledTimer(withTimeInterval: 0.1, repeats: true) { [weak self] _ in self?.publish() }
    }
    override func viewDidAppear(_ a: Bool) { super.viewDidAppear(a); field.becomeFirstResponder() }

    /// Where every key is on screen right now
    private func publish() {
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
        logLabel.accessibilityLabel = KeysView.log.prefix(90).joined(separator: " ")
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
