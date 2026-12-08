import UIKit

@objc(SceneDelegate)
final class SceneDelegate: UIResponder, UIWindowSceneDelegate {

    var window: UIWindow?

    func scene(_ scene: UIScene,
               willConnectTo session: UISceneSession,
               options connectionOptions: UIScene.ConnectionOptions) {
        guard let windowScene = scene as? UIWindowScene else { return }
        let win = UIWindow(windowScene: windowScene)
        win.backgroundColor = Theme.bg
        win.rootViewController = MainViewController()
        win.makeKeyAndVisible()
        window = win
        ObserverEngine.shared.attach(windowScene: windowScene)
    }

    func sceneDidBecomeActive(_ scene: UIScene) {
        ObserverEngine.shared.start()
    }

    func sceneWillResignActive(_ scene: UIScene) {
        ObserverEngine.shared.stop()
    }
}

