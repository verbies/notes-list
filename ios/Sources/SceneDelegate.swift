import UIKit

/// iOS 27 apps start through a scene. This also lets the app fill the iPhone Duo's
/// inner screen and resize when it folds or unfolds. Links from widgets (notesapp://…)
/// and Home Screen quick actions arrive here too.
final class SceneDelegate: UIResponder, UIWindowSceneDelegate {
    var window: UIWindow?

    func scene(_ scene: UIScene, willConnectTo session: UISceneSession,
               options connectionOptions: UIScene.ConnectionOptions) {
        guard let windowScene = scene as? UIWindowScene else { return }
        let window = UIWindow(windowScene: windowScene)
        window.backgroundColor = WebViewController.background
        window.rootViewController = WebViewController()
        window.makeKeyAndVisible()
        self.window = window

        if let item = connectionOptions.shortcutItem { AppRouter.shared.open(item.type) }
        if let url = connectionOptions.urlContexts.first?.url {
            if !WebViewController.receive(url), let r = AppRouter.route(from: url) { AppRouter.shared.open(r) }
        }
    }

    func scene(_ scene: UIScene, openURLContexts URLContexts: Set<UIOpenURLContext>) {
        for ctx in URLContexts {
            let url = ctx.url
            if !WebViewController.receive(url), let r = AppRouter.route(from: url) { AppRouter.shared.open(r) }
        }
    }

    func windowScene(_ windowScene: UIWindowScene, performActionFor shortcutItem: UIApplicationShortcutItem,
                     completionHandler: @escaping (Bool) -> Void) {
        AppRouter.shared.open(shortcutItem.type)
        completionHandler(true)
    }
}
