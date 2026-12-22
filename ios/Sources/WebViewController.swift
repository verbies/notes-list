import UIKit
import WebKit

/// Full-screen web view that runs the Notes web app from Vercel.
/// Site updates show up on the next launch without rebuilding the app.
final class WebViewController: UIViewController, WKNavigationDelegate, WKUIDelegate, WKScriptMessageHandler {

    /// Change this if the site moves to a new address (also update WKAppBoundDomains in project.yml).
    static let appURL = URL(string: "https://notes-app-vercel-chi.vercel.app/")!
    static let background = UIColor(red: 16/255, green: 17/255, blue: 19/255, alpha: 1)

    private var webView: WKWebView!
    /// True once the page has said it's ready for routes and queued ops
    private(set) var isReady = false
    private var triedCache = false
    private lazy var offlineView = makeOfflineView()

    override var preferredStatusBarStyle: UIStatusBarStyle { .lightContent }

    override func loadView() {
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .default()          // keeps your notes between launches
        config.limitsNavigationsToAppBoundDomains = true
        config.allowsInlineMediaPlayback = true
        config.applicationNameForUserAgent = "Mobile/15E148 NotesApp/1.3"   // tells the page it's inside the app
        config.userContentController.add(WeakMessageHandler(self), name: "native")

        let web = WKWebView(frame: .zero, configuration: config)
        web.navigationDelegate = self
        web.uiDelegate = self
        web.isOpaque = false
        web.backgroundColor = Self.background
        web.scrollView.backgroundColor = Self.background
        web.scrollView.contentInsetAdjustmentBehavior = .never   // the page handles the notch and home bar itself
        web.scrollView.bounces = false
        web.allowsBackForwardNavigationGestures = false
        web.allowsLinkPreview = false
        web.scrollView.isScrollEnabled = false                 // the page scrolls its own panels; stop the whole page from shifting
        web.hideKeyboardAccessoryBar()                          // removes the up / down / Done bar above the keyboard
        if #available(iOS 16.4, *) { web.isInspectable = true }
        webView = web
        view = web
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        AppRouter.shared.web = self
        load(policy: .useProtocolCachePolicy)
        NotificationCenter.default.addObserver(self, selector: #selector(deliverPending), name: UIApplication.didBecomeActiveNotification, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(deliverPending), name: .notesOps, object: nil)
    }

    // MARK: Messages from the page

    func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
        guard let body = message.body as? [String: Any], let type = body["type"] as? String else { return }
        switch type {
        case "ready":
            isReady = true
            deliverPending()
        case "sync":
            Bridge.handleSync(body)
            reportPermission()
        case "timer":
            Bridge.handleTimer(body["state"])
        case "openSettings":
            var url = URL(string: UIApplication.openSettingsURLString)
            if body["to"] as? String == "notifications", #available(iOS 16.0, *) {
                url = URL(string: UIApplication.openNotificationSettingsURLString)
            }
            if let url { UIApplication.shared.open(url) }
        case "labels", "deleteLabel", "moveLabel", "pickLabel", "shareLabels", "clearLabels":
            handleLabelMessage(type, body)
        default: break
        }
    }

    /// Hands the page anything done outside it (notification buttons, widgets, Siri, the keyboard) and any link to open.
    @objc func deliverPending() {
        guard isReady, UIApplication.shared.applicationState != .background else { return }
        reportKeyboard()
        let ops = SharedStore.takeOps()
        let route = AppRouter.shared.takeRoute()
        if ops.isEmpty && route == nil { return }
        var msg: [String: Any] = ["ops": ops]
        if let route { msg["open"] = route }
        send(msg) { ok in if !ok { ops.forEach(SharedStore.addOp) } }
    }

    func deliver(route: String) { send(["open": route]) }

    func send(_ msg: [String: Any], done: ((Bool) -> Void)? = nil) {
        guard let d = try? JSONSerialization.data(withJSONObject: msg), let json = String(data: d, encoding: .utf8) else { done?(false); return }
        webView.evaluateJavaScript("window.NB&&NB.recv(\(json));true") { r, err in done?(err == nil && (r as? Bool) == true) }
    }

    /// Tells Settings › Keyboard whether the Notes keyboard is added, has Full Access and can see the shared data
    private func reportKeyboard() {
        let me = Bundle.main.bundleIdentifier ?? "com.verbies.notes"
        let enabled = (UserDefaults.standard.array(forKey: "AppleKeyboards") as? [String])?
            .contains { $0.hasPrefix(me + ".") } ?? false
        var st: [String: Any] = ["group": SharedStore.container != nil, "enabled": enabled]
        if let u = SharedStore.url("kbstatus.json"), let d = try? Data(contentsOf: u),
           let o = try? JSONSerialization.jsonObject(with: d) as? [String: Any] {
            st["seen"] = o["at"]; st["full"] = o["fullAccess"]
        }
        send(["kb": st])
    }

    private func reportPermission() {
        Notifier.withPermission { ok in
            DispatchQueue.main.async {
                self.send(["perm": ok ? "Sounds, banners and Lock Screen" : "Notifications are off for Notes · tap to turn them on"])
            }
        }
    }

    // MARK: Screen size, rotation and the side strip (iPhone Duo)

    /// Phones stay upright. Big screens, like the iPhone Duo opened up, turn with the device.
    override var supportedInterfaceOrientations: UIInterfaceOrientationMask {
        if UIDevice.current.userInterfaceIdiom == .pad { return .all }
        let b = view.window?.bounds ?? view.bounds
        return min(b.width, b.height) >= 600 ? .allButUpsideDown : .portrait
    }

    override func viewWillTransition(to size: CGSize, with coordinator: UIViewControllerTransitionCoordinator) {
        super.viewWillTransition(to: size, with: coordinator)
        coordinator.animate(alongsideTransition: nil) { _ in
            if #available(iOS 16.0, *) { self.setNeedsUpdateOfSupportedInterfaceOrientations() }
            self.sendInsets()
        }
    }

    override func viewSafeAreaInsetsDidChange() {
        super.viewSafeAreaInsetsDidChange()
        sendInsets()
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        sendInsets()
    }

    private var lastInsets: UIEdgeInsets?

    /// Hands the screen's safe area to the page, so it can keep buttons clear of the camera strip
    /// even if the web view reports it as zero.
    private func sendInsets(force: Bool = false) {
        let i = view.safeAreaInsets
        if !force, i == lastInsets { return }
        lastInsets = i
        let js = "(function(s){s.setProperty('--nst','\(i.top)px');s.setProperty('--nsb','\(i.bottom)px');s.setProperty('--nsl','\(i.left)px');s.setProperty('--nsr','\(i.right)px');window.dispatchEvent(new Event('nativeinsets'))})(document.documentElement.style)"
        webView?.evaluateJavaScript(js, completionHandler: nil)
    }

    private func load(policy: URLRequest.CachePolicy) {
        isReady = false
        webView.load(URLRequest(url: Self.appURL, cachePolicy: policy, timeoutInterval: 12))
    }

    // MARK: Loading and offline fallback

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        offlineView.removeFromSuperview()
        triedCache = false
        sendInsets(force: true)
    }

    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        handleLoadFailure()
    }

    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        handleLoadFailure()
    }

    private func handleLoadFailure() {
        if !triedCache {
            triedCache = true
            load(policy: .returnCacheDataDontLoad)   // use the last copy the phone saw
        } else {
            showOffline()
        }
    }

    // The page went blank after iOS reclaimed memory in the background: reload it
    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
        isReady = false
        webView.reload()
    }

    // Links to other sites open in Safari instead of inside the app
    func webView(_ webView: WKWebView,
                 decidePolicyFor navigationAction: WKNavigationAction,
                 decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
        if let url = navigationAction.request.url,
           url.host != Self.appURL.host,
           navigationAction.targetFrame?.isMainFrame ?? true,
           ["http", "https", "mailto", "tel", "sms"].contains(url.scheme ?? "") {
            UIApplication.shared.open(url)
            decisionHandler(.cancel)
            return
        }
        decisionHandler(.allow)
    }

    // Native alert, confirm and prompt for any page script that uses them
    func webView(_ webView: WKWebView, runJavaScriptAlertPanelWithMessage message: String,
                 initiatedByFrame frame: WKFrameInfo, completionHandler: @escaping () -> Void) {
        let alert = UIAlertController(title: nil, message: message, preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: "OK", style: .default) { _ in completionHandler() })
        present(alert, animated: true)
    }

    func webView(_ webView: WKWebView, runJavaScriptConfirmPanelWithMessage message: String,
                 initiatedByFrame frame: WKFrameInfo, completionHandler: @escaping (Bool) -> Void) {
        let alert = UIAlertController(title: nil, message: message, preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: "Cancel", style: .cancel) { _ in completionHandler(false) })
        alert.addAction(UIAlertAction(title: "OK", style: .default) { _ in completionHandler(true) })
        present(alert, animated: true)
    }

    // MARK: Offline screen (only shown if the app has never loaded before and there's no connection)

    private func showOffline() {
        guard offlineView.superview == nil else { return }
        offlineView.frame = view.bounds
        offlineView.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        view.addSubview(offlineView)
    }

    @objc private func retry() {
        triedCache = false
        load(policy: .reloadIgnoringLocalCacheData)
    }

    private func makeOfflineView() -> UIView {
        let container = UIView()
        container.backgroundColor = Self.background

        let title = UILabel()
        title.text = "You're offline"
        title.font = .systemFont(ofSize: 20, weight: .semibold)
        title.textColor = .white

        let body = UILabel()
        body.text = "Connect to the internet once so Notes can save a copy to this phone."
        body.font = .systemFont(ofSize: 15)
        body.textColor = UIColor(white: 0.62, alpha: 1)
        body.numberOfLines = 0
        body.textAlignment = .center

        let button = UIButton(type: .system)
        button.setTitle("Try again", for: .normal)
        button.titleLabel?.font = .systemFont(ofSize: 17, weight: .medium)
        button.tintColor = UIColor(red: 148/255, green: 166/255, blue: 255/255, alpha: 1)
        button.addTarget(self, action: #selector(retry), for: .touchUpInside)

        let stack = UIStackView(arrangedSubviews: [title, body, button])
        stack.axis = .vertical
        stack.alignment = .center
        stack.spacing = 12
        stack.translatesAutoresizingMaskIntoConstraints = false
        container.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.centerYAnchor.constraint(equalTo: container.centerYAnchor),
            stack.leadingAnchor.constraint(equalTo: container.leadingAnchor, constant: 40),
            stack.trailingAnchor.constraint(equalTo: container.trailingAnchor, constant: -40),
        ])
        return container
    }
}

/// Keeps the page's message handler from holding on to the view controller forever
private final class WeakMessageHandler: NSObject, WKScriptMessageHandler {
    weak var target: WKScriptMessageHandler?
    init(_ target: WKScriptMessageHandler) { self.target = target }
    func userContentController(_ c: WKUserContentController, didReceive m: WKScriptMessage) {
        target?.userContentController(c, didReceive: m)
    }
}
