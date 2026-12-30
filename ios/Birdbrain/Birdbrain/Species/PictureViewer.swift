import SwiftUI
import UIKit

/// A bird's picture on the whole screen (DECISIONS.md #233), opened by a tap on it: pinch or double-tap to look closer,
/// "Close" to go back. The credit stays under it, as plain text.
struct PictureViewer: View {
    let title: String
    let picture: URL
    let credit: WikiClient.ImageCredit?
    @State private var image: UIImage?
    @State private var failed = false
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text(verbatim: title).font(.headline).lineLimit(1)
                Spacer()
                Button("Close") { dismiss() }.font(.headline).frame(minHeight: 44)
            }
            .padding(.horizontal, 16)
            ZStack {
                if let image {
                    ZoomingPicture(image: image).accessibilityLabel("\(title) (Wikipedia image)")
                } else if failed {
                    Text("The picture couldn’t be loaded.").foregroundStyle(.secondary)
                } else {
                    ProgressView()
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            if let credit {
                VStack(spacing: 2) {
                    Text(verbatim: credit.line)
                    if let address = credit.licenseAddress { Text(verbatim: address) }
                }
                .font(.caption).foregroundStyle(.secondary).multilineTextAlignment(.center)
                .padding(.horizontal, 16).padding(.vertical, 8)
            }
        }
        .background(Color.black)
        .foregroundStyle(.white)
        .tint(.white)
        .environment(\.colorScheme, .dark)
        .task {
            // The page's own picture at once (it is cached), then the sharper one.
            image = await Self.load(picture)
            if let large = WikiClient.larger(picture.absoluteString).flatMap(URL.init(string:)), let sharp = await Self.load(large) { image = sharp }
            failed = image == nil
        }
    }

    private static func load(_ url: URL) async -> UIImage? {
        var request = URLRequest(url: url, cachePolicy: .returnCacheDataElseLoad)
        request.setValue(WikiClient.userAgent, forHTTPHeaderField: "User-Agent")
        guard let (data, response) = try? await URLSession.shared.data(for: request),
              (response as? HTTPURLResponse)?.statusCode == 200 else { return nil }
        return UIImage(data: data)
    }
}

/// The system's own scrolling and zooming, which SwiftUI has no equal for: 1x fits the screen, up to 5x.
private struct ZoomingPicture: UIViewRepresentable {
    let image: UIImage

    func makeUIView(context: Context) -> ZoomView { ZoomView() }
    func updateUIView(_ view: ZoomView, context: Context) { view.picture.image = image }

    final class ZoomView: UIScrollView, UIScrollViewDelegate {
        let picture = UIImageView()

        init() {
            super.init(frame: .zero)
            delegate = self
            maximumZoomScale = 5
            showsHorizontalScrollIndicator = false
            showsVerticalScrollIndicator = false
            contentInsetAdjustmentBehavior = .never
            picture.contentMode = .scaleAspectFit
            picture.isAccessibilityElement = false
            addSubview(picture)
            let twice = UITapGestureRecognizer(target: self, action: #selector(tappedTwice(_:)))
            twice.numberOfTapsRequired = 2
            addGestureRecognizer(twice)
        }

        required init?(coder: NSCoder) { nil }

        override func layoutSubviews() {
            super.layoutSubviews()
            guard zoomScale == 1, picture.frame.size != bounds.size else { return }
            picture.frame = CGRect(origin: .zero, size: bounds.size)
            contentSize = bounds.size
        }

        func viewForZooming(in scrollView: UIScrollView) -> UIView? { picture }

        @objc private func tappedTwice(_ tap: UITapGestureRecognizer) {
            guard zoomScale == 1 else { return setZoomScale(1, animated: true) }
            let p = tap.location(in: picture), size = CGSize(width: bounds.width / 2.5, height: bounds.height / 2.5)
            zoom(to: CGRect(origin: CGPoint(x: p.x - size.width / 2, y: p.y - size.height / 2), size: size), animated: true)
        }
    }
}
