import SwiftUI
import UIKit

/// Full-screen photo: pinch / double-tap to zoom, author + licence shown (Wikimedia Commons).
struct PhotoViewer: View {
    let poi: POI
    @Environment(\.dismiss) private var dismiss
    @State private var image: UIImage?
    @State private var failed = false

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            if let image {
                ZoomableImage(image: image).ignoresSafeArea()
            } else if failed {
                Label("Fotku se nepodařilo načíst", systemImage: "wifi.exclamationmark").foregroundStyle(.white)
            } else {
                ProgressView().tint(.white)
            }
        }
        .overlay(alignment: .topTrailing) {
            Button { dismiss() } label: {
                Image(systemName: "xmark").font(.headline).frame(width: 30, height: 30)
            }
            .buttonStyle(.glass)
            .padding()
            .accessibilityLabel("Zavřít")
        }
        .overlay(alignment: .bottom) {
            VStack(spacing: 4) {
                Text(poi.displayName).font(.headline)
                if let credit = poi.imageCredit {
                    if let url = poi.imagePageURL {
                        Link(destination: url) { Text("Foto: \(credit)").font(.caption).underline() }
                    } else {
                        Text("Foto: \(credit)").font(.caption)
                    }
                }
            }
            .foregroundStyle(.white)
            .multilineTextAlignment(.center)
            .padding(.horizontal, 20)
            .padding(.vertical, 12)
            .frame(maxWidth: .infinity)
            .background(LinearGradient(colors: [.clear, .black.opacity(0.7)], startPoint: .top, endPoint: .bottom))
        }
        .statusBarHidden()
        .task { await load() }
    }

    private func load() async {
        guard let url = poi.imageURL(width: 2400) else { failed = true; return }
        do {
            let (data, _) = try await URLSession.shared.data(from: url)
            if let img = UIImage(data: data) { image = img } else { failed = true }
        } catch {
            failed = true
        }
    }
}

/// UIScrollView based zoom (smooth pinch, double tap, panning when zoomed).
struct ZoomableImage: UIViewRepresentable {
    let image: UIImage

    func makeUIView(context: Context) -> ZoomScrollView { ZoomScrollView(image: image) }
    func updateUIView(_ view: ZoomScrollView, context: Context) {}
}

final class ZoomScrollView: UIScrollView, UIScrollViewDelegate {
    private let imageView: UIImageView
    private var lastSize: CGSize = .zero

    init(image: UIImage) {
        imageView = UIImageView(image: image)
        super.init(frame: .zero)
        delegate = self
        showsVerticalScrollIndicator = false
        showsHorizontalScrollIndicator = false
        decelerationRate = .fast
        contentInsetAdjustmentBehavior = .never
        addSubview(imageView)
        let double = UITapGestureRecognizer(target: self, action: #selector(doubleTap(_:)))
        double.numberOfTapsRequired = 2
        addGestureRecognizer(double)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func layoutSubviews() {
        super.layoutSubviews()
        guard bounds.size != lastSize, let img = imageView.image, img.size.width > 0 else { center(); return }
        lastSize = bounds.size
        imageView.frame = CGRect(origin: .zero, size: img.size)
        contentSize = img.size
        let fit = min(bounds.width / img.size.width, bounds.height / img.size.height)
        minimumZoomScale = fit
        maximumZoomScale = max(fit * 6, 1)
        zoomScale = fit
        center()
    }

    private func center() {
        let w = imageView.frame.width, h = imageView.frame.height
        contentInset = UIEdgeInsets(top: max((bounds.height - h) / 2, 0), left: max((bounds.width - w) / 2, 0), bottom: 0, right: 0)
    }

    func viewForZooming(in scrollView: UIScrollView) -> UIView? { imageView }
    func scrollViewDidZoom(_ scrollView: UIScrollView) { center() }

    @objc private func doubleTap(_ g: UITapGestureRecognizer) {
        if zoomScale > minimumZoomScale * 1.05 {
            setZoomScale(minimumZoomScale, animated: true)
        } else {
            let p = g.location(in: imageView)
            let scale = min(minimumZoomScale * 3, maximumZoomScale)
            let size = CGSize(width: bounds.width / scale, height: bounds.height / scale)
            zoom(to: CGRect(x: p.x - size.width / 2, y: p.y - size.height / 2, width: size.width, height: size.height), animated: true)
        }
    }
}
