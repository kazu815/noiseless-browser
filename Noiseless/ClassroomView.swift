import SwiftUI
import UIKit
import PhotosUI

/// iPad-only "ClassRoom" screen. The frame artwork (1179x819) is stretched
/// edge-to-edge over the whole screen so there is no letterbox band; the
/// transparent center shows the original background color (245,245,245),
/// an optional pasted image (pinch to zoom / two-finger move), and freehand
/// drawing (one finger, thin smooth black line). The frame always stays on
/// top of the image and the drawing.
struct ClassroomView: View {
    var onClose: () -> Void

    @AppStorage("classroomTitle") private var title: String = ""
    @AppStorage("classroomName") private var name: String = ""
    @State private var pickedItem: PhotosPickerItem?
    @State private var showPicker = false
    @State private var pastedImage: UIImage?
    @FocusState private var focusedField: Field?

    private enum Field { case title, name }

    // Reference artwork size; all coordinates below are in this space and
    // scaled independently on X/Y so the frame touches every screen edge.
    private let refW: CGFloat = 1179
    private let refH: CGFloat = 819
    private let bg = Color(red: 245.0 / 255.0, green: 245.0 / 255.0, blue: 245.0 / 255.0)

    var body: some View {
        GeometryReader { geo in
            let sx = geo.size.width / refW
            let sy = geo.size.height / refH
            ZStack(alignment: .topLeading) {
                bg.ignoresSafeArea()

                // Pasted image + drawing, clipped to the canvas area
                // (x 0-1137, y 90-799 in reference space).
                ClassroomCanvasRepresentable(
                    image: pastedImage,
                    onLongPress: { showPicker = true }
                )
                .frame(width: 1137 * sx, height: 709 * sy)
                .offset(x: 0, y: 90 * sy)
                .clipped()

                // Frame artwork, always frontmost over image/drawing.
                if let frame = ClassroomAsset.image {
                    Image(uiImage: frame)
                        .resizable()
                        .frame(width: geo.size.width, height: geo.size.height)
                        .allowsHitTesting(false)
                }

                statusBar(sx: sx, sy: sy)

                // Editable title where "4 Skills Extras" used to be.
                TextField("", text: $title)
                    .font(.system(size: 16 * sy, weight: .medium))
                    .foregroundColor(Color.black.opacity(0.85))
                    .multilineTextAlignment(.leading)
                    .autocorrectionDisabled()
                    .focused($focusedField, equals: .title)
                    .frame(width: 230 * sx, height: 42 * sy, alignment: .leading)
                    .offset(x: 118 * sx, y: 38 * sy)

                // Editable name on the blue button, white and centered.
                TextField("", text: $name)
                    .font(.system(size: 14 * sy, weight: .medium))
                    .foregroundColor(.white)
                    .multilineTextAlignment(.center)
                    .autocorrectionDisabled()
                    .focused($focusedField, equals: .name)
                    .frame(width: 150 * sx, height: 37 * sy)
                    .offset(x: 978 * sx, y: 96 * sy)

                // Invisible tap target over the artwork's 「閉じる」.
                Button(action: onClose) {
                    Color.clear
                        .frame(width: 60 * sx, height: 62 * sy)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .offset(x: 0, y: 28 * sy)
                .accessibilityLabel("閉じる")
            }
            .frame(width: geo.size.width, height: geo.size.height)
        }
        .ignoresSafeArea()
        .statusBarHidden(true)
        .photosPicker(isPresented: $showPicker, selection: $pickedItem, matching: .images)
        .onChange(of: pickedItem) { item in
            guard let item = item else { return }
            Task {
                if let data = try? await item.loadTransferable(type: Data.self),
                   let image = UIImage(data: data) {
                    await MainActor.run { pastedImage = image }
                }
            }
        }
    }

    /// Reproduces the erased status strip: current time/date + "ClassRoom"
    /// on the left, signal/wifi/battery glyphs on the right, in the same
    /// light band the artwork already has (no visible seam).
    private func statusBar(sx: CGFloat, sy: CGFloat) -> some View {
        TimelineView(.periodic(from: .now, by: 20)) { context in
            HStack(spacing: 6 * sx) {
                Text(Self.statusText(for: context.date))
                    .font(.system(size: 13 * sy, weight: .semibold))
                    .foregroundColor(.black)
                Text("ClassRoom")
                    .font(.system(size: 13 * sy, weight: .semibold))
                    .foregroundColor(.black)
                Spacer()
                Image(systemName: "wifi")
                    .font(.system(size: 12 * sy, weight: .semibold))
                    .foregroundColor(.black)
                Image(systemName: "battery.100")
                    .font(.system(size: 14 * sy))
                    .foregroundColor(.black)
            }
            .padding(.horizontal, 14 * sx)
            .frame(height: 27 * sy)
        }
        .allowsHitTesting(false)
    }

    private static func statusText(for date: Date) -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "ja_JP")
        f.dateFormat = "H:mm  M月d日(E)"
        return f.string(from: date)
    }
}

// MARK: - Canvas (pasted image transform + freehand drawing)

struct ClassroomCanvasRepresentable: UIViewRepresentable {
    var image: UIImage?
    var onLongPress: () -> Void

    func makeUIView(context: Context) -> ClassroomCanvasView {
        let view = ClassroomCanvasView()
        view.onLongPress = onLongPress
        return view
    }

    func updateUIView(_ view: ClassroomCanvasView, context: Context) {
        view.onLongPress = onLongPress
        view.setImage(image)
    }
}

/// One-finger drag draws a thin smooth black line (like the original
/// 「書く」 pen). Two fingers pinch-zoom and move the pasted image under
/// the frame. Long press asks for a new image.
final class ClassroomCanvasView: UIView, UIGestureRecognizerDelegate {
    var onLongPress: (() -> Void)?

    private let imageView = UIImageView()
    private var currentImage: UIImage?
    private var imageScale: CGFloat = 1
    private var imageOffset: CGPoint = .zero

    private var strokes: [[CGPoint]] = []
    private var currentStroke: [CGPoint] = []
    // Strokes render in an overlay above the pasted image (drawRect of
    // this view would be underneath the image subview).
    private let strokeView = StrokeOverlayView()

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = UIColor(red: 245.0 / 255.0, green: 245.0 / 255.0,
                                  blue: 245.0 / 255.0, alpha: 1)
        clipsToBounds = true
        isMultipleTouchEnabled = true
        imageView.contentMode = .scaleAspectFit
        addSubview(imageView)
        strokeView.backgroundColor = .clear
        strokeView.isUserInteractionEnabled = false
        addSubview(strokeView)

        let draw = UIPanGestureRecognizer(target: self, action: #selector(handleDraw(_:)))
        draw.minimumNumberOfTouches = 1
        draw.maximumNumberOfTouches = 1
        draw.delegate = self
        addGestureRecognizer(draw)

        let pinch = UIPinchGestureRecognizer(target: self, action: #selector(handlePinch(_:)))
        pinch.delegate = self
        addGestureRecognizer(pinch)

        let move = UIPanGestureRecognizer(target: self, action: #selector(handleMove(_:)))
        move.minimumNumberOfTouches = 2
        move.maximumNumberOfTouches = 2
        move.delegate = self
        addGestureRecognizer(move)

        let longPress = UILongPressGestureRecognizer(target: self, action: #selector(handleLongPress(_:)))
        longPress.minimumPressDuration = 0.55
        longPress.delegate = self
        addGestureRecognizer(longPress)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    func setImage(_ image: UIImage?) {
        guard image !== currentImage else { return }
        currentImage = image
        imageView.image = image
        imageScale = 1
        imageOffset = .zero
        setNeedsLayout()
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        strokeView.frame = bounds
        layoutImage()
    }

    private func refreshStrokes() {
        strokeView.strokes = strokes + [currentStroke]
        strokeView.setNeedsDisplay()
    }

    private func layoutImage() {
        guard currentImage != nil else {
            imageView.frame = .zero
            return
        }
        // Base frame fills the canvas; scale/offset apply on top so the
        // image can be zoomed and moved freely under the frame.
        let base = bounds
        let w = base.width * imageScale
        let h = base.height * imageScale
        imageView.frame = CGRect(
            x: base.midX - w / 2 + imageOffset.x,
            y: base.midY - h / 2 + imageOffset.y,
            width: w, height: h
        )
    }

    // MARK: Gestures

    @objc private func handleDraw(_ gesture: UIPanGestureRecognizer) {
        let point = gesture.location(in: self)
        switch gesture.state {
        case .began:
            currentStroke = [point]
        case .changed:
            currentStroke.append(point)
            refreshStrokes()
        case .ended, .cancelled, .failed:
            if currentStroke.count > 1 {
                strokes.append(currentStroke)
            }
            currentStroke = []
            refreshStrokes()
        default:
            break
        }
    }

    @objc private func handlePinch(_ gesture: UIPinchGestureRecognizer) {
        guard gesture.state == .changed else { return }
        imageScale = min(max(imageScale * gesture.scale, 0.2), 8)
        gesture.scale = 1
        layoutImage()
    }

    @objc private func handleMove(_ gesture: UIPanGestureRecognizer) {
        guard gesture.state == .changed else { return }
        let delta = gesture.translation(in: self)
        gesture.setTranslation(.zero, in: self)
        imageOffset.x += delta.x
        imageOffset.y += delta.y
        layoutImage()
    }

    @objc private func handleLongPress(_ gesture: UILongPressGestureRecognizer) {
        if gesture.state == .began {
            // A long press is for picking an image, not for drawing.
            currentStroke = []
            refreshStrokes()
            onLongPress?()
        }
    }

    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer,
                           shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool {
        // Pinch + two-finger move together; drawing stays exclusive.
        let pair = [gestureRecognizer, other]
        let hasPinch = pair.contains(where: { $0 is UIPinchGestureRecognizer })
        let hasTwoFingerPan = pair.contains(where: {
            ($0 as? UIPanGestureRecognizer)?.minimumNumberOfTouches == 2
        })
        return hasPinch && hasTwoFingerPan
    }

}

/// Transparent overlay that renders the freehand strokes: thin (2pt),
/// smooth (quadratic through midpoints), black — like the original pen.
final class StrokeOverlayView: UIView {
    var strokes: [[CGPoint]] = []

    override func draw(_ rect: CGRect) {
        UIColor.black.setStroke()
        for stroke in strokes where stroke.count > 1 {
            let path = UIBezierPath()
            path.lineWidth = 2
            path.lineCapStyle = .round
            path.lineJoinStyle = .round
            path.move(to: stroke[0])
            for i in 1..<stroke.count {
                let mid = CGPoint(x: (stroke[i - 1].x + stroke[i].x) / 2,
                                  y: (stroke[i - 1].y + stroke[i].y) / 2)
                path.addQuadCurve(to: mid, controlPoint: stroke[i - 1])
            }
            path.addLine(to: stroke[stroke.count - 1])
            path.stroke()
        }
    }
}
