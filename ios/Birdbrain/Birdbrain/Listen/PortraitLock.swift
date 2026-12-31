import UIKit

/// Keeps an iPhone's screen in portrait while listening (DECISIONS.md #215; the web app's `upright.ts`, #142, which can
/// only turn its own picture back). Tipping the phone over to point its bottom at a bird passes it through sideways:
/// iOS turned the app to landscape and left it there, because an iPhone never turns an app to upside-down portrait.
/// ⇅ Flip turns the picture for a phone held that way. When listening stops the app turns with the phone again.
final class PortraitLock: NSObject, UIApplicationDelegate {
    private(set) static var on = false

    /// What the app may turn to: portrait only while locked on an iPhone, else what the target's settings allow.
    static func orientations(locked: Bool, phone: Bool) -> UIInterfaceOrientationMask {
        guard phone else { return .all }
        return locked ? .portrait : .allButUpsideDown
    }

    static func set(_ value: Bool) {
        guard value != on else { return }
        on = value
        for case let scene as UIWindowScene in UIApplication.shared.connectedScenes {
            for window in scene.windows { window.rootViewController?.setNeedsUpdateOfSupportedInterfaceOrientations() }
            // Started with the screen already sideways: bring it back now.
            if value && scene.traitCollection.userInterfaceIdiom == .phone {
                scene.requestGeometryUpdate(.iOS(interfaceOrientations: .portrait))
            }
        }
    }

    func application(_ application: UIApplication, supportedInterfaceOrientationsFor window: UIWindow?) -> UIInterfaceOrientationMask {
        #if DEBUG
        if ShotDemo.wanted { return .portrait } // the phone may lie on its side while pictures are taken (#234)
        #endif
        return Self.orientations(locked: Self.on, phone: UIDevice.current.userInterfaceIdiom == .phone)
    }
}
