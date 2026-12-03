import UIKit
import Capacitor

class SceneDelegate: UIResponder, UIWindowSceneDelegate {
    var window: UIWindow?

    func scene(_ scene: UIScene, willConnectTo session: UISceneSession, options connectionOptions: UIScene.ConnectionOptions) {
        guard let windowScene = scene as? UIWindowScene else { return }

        window = UIWindow(windowScene: windowScene)
        window?.rootViewController = CAPBridgeViewController()
        window?.makeKeyAndVisible()

        SceneDelegateProxy.shared.scene(scene, willConnectTo: session, options: connectionOptions)
    }

    func scene(_ scene: UIScene, openURLContexts URLContexts: Set<UIOpenURLContext>) {
        SceneDelegateProxy.shared.scene(scene, openURLContexts: URLContexts)
    }

    func scene(_ scene: UIScene, continue userActivity: NSUserActivity) {
        SceneDelegateProxy.shared.scene(scene, continue: userActivity)
        openStudioLink(userActivity.webpageURL)
    }

    // Decision 127: a Universal Link for this studio's member host (an email
    // link, the payment return) opens in the app. The rule matches
    // native/lib/shell.mjs resolveDeepLink: https, exactly the member host.
    // While the bundled launcher is still showing, it picks the link up itself
    // (App.getLaunchUrl / appUrlOpen), so this only acts once the member app or
    // the offline page is on screen.
    private func openStudioLink(_ url: URL?) {
        guard let url = url,
              let vc = window?.rootViewController as? CAPBridgeViewController,
              let bridge = vc.bridge,
              let webView = vc.webView else { return }
        let host = bridge.config.getPluginConfig("StudiiorShell").getString("memberHost") ?? ""
        guard url.scheme == "https", !host.isEmpty,
              url.host?.lowercased() == host,
              url.user == nil, url.password == nil,
              url.port == nil || url.port == 443 else { return }
        if let current = webView.url,
           current.absoluteString.hasPrefix(bridge.config.localURL.absoluteString),
           current.path == "/" || current.path == "/index.html" {
            return
        }
        webView.load(URLRequest(url: url))
    }
}
