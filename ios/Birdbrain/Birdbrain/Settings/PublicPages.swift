import SwiftUI

/// The privacy policy and support pages on the web app's site (DECISIONS.md #228), which the App Store listing also
/// names. Apple asks for the policy to be easy to reach inside the app too.
nonisolated enum PublicPages {
    static let privacy = URL(string: "https://sabihs-birdbrain.vercel.app/privacy.html")!
    static let support = URL(string: "https://sabihs-birdbrain.vercel.app/support.html")!
}
