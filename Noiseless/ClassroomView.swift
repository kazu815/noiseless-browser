import SwiftUI
import UIKit
import PhotosUI

/// iPad-only "ClassRoom" screen. The frame is drawn entirely with
/// SwiftUI shapes / SF Symbols / text (see ClassroomFrameView) in a
/// 1179x819 reference coordinate space, stretched edge-to-edge over the
/// whole screen so there is no letterbox band and it stays sharp at any
/// iPad resolution. The center shows the background color (245,245,245),
/// an optional pasted image (pinch to zoom / two-finger move), and
/// freehand drawing (one finger, thin smooth black line). The frame
/// always stays on top of the image and the drawing.
struct ClassroomView: View {
    var onClose: () -> Void

    @AppStorage("classroomTitle") private var title: String = "4 Skills Extras"
    @AppStorage("classroomName") private var name: String = ""
    @State private var pickedItem: PhotosPickerItem?
    @State private var showPicker = false
    @State private var pastedImage: UIImage?
    @State private var canvasController = ClassroomCanvasController()
    @FocusState private var focusedField: Field?

    private enum Field { case title, name }

    // Reference artwork size; all coordinates below are in this space.
    // Positions scale independently on X/Y so the frame touches every
    // screen edge; glyph/font sizes use the smaller scale so nothing is
    // distorted when the aspect ratio differs from the reference.
    private let refW: CGFloat = 1179
    private let refH: CGFloat = 819
    private let bg = Color(red: 245.0 / 255.0, green: 245.0 / 255.0, blue: 245.0 / 255.0)

    var body: some View {
        GeometryReader { geo in
            let sx = geo.size.width / refW
            let sy = geo.size.height / refH
            let s = min(sx, sy)
            ZStack(alignment: .topLeading) {
                bg.ignoresSafeArea()

                // Pasted image + drawing, clipped to the canvas area
                // (x 0-1137, y 86-799 in reference space).
                ClassroomCanvasRepresentable(
                    image: pastedImage,
                    controller: canvasController,
                    onLongPress: { showPicker = true }
                )
                .frame(width: 1137 * sx, height: 713 * sy)
                // Clip before offset: clipped() after offset() would clip
                // to the un-shifted layout frame and cut off the bottom
                // 86*sy of the canvas.
                .clipped()
                .offset(x: 0, y: 86 * sy)

                // Vector frame, always frontmost over image/drawing.
                ClassroomFrameView(size: geo.size)
                    .allowsHitTesting(false)

                // Editable title next to the 「+」.
                TextField("", text: $title)
                    .font(.system(size: 17 * s))
                    .foregroundColor(Color.black.opacity(0.85))
                    .multilineTextAlignment(.leading)
                    .autocorrectionDisabled()
                    .focused($focusedField, equals: .title)
                    .frame(width: 240 * sx, height: 34 * sy, alignment: .leading)
                    .offset(x: 120 * sx, y: 40 * sy)

                // Editable name on the blue button, white and centered.
                TextField("", text: $name, prompt: Text("名前").foregroundColor(Color.white.opacity(0.75)))
                    .font(.system(size: 14.5 * s, weight: .medium))
                    .foregroundColor(.white)
                    .multilineTextAlignment(.center)
                    .autocorrectionDisabled()
                    .focused($focusedField, equals: .name)
                    .frame(width: 150 * sx, height: 28 * sy)
                    .offset(x: 978 * sx, y: 96 * sy)

                // Invisible tap target over the frame's 「閉じる」.
                Button(action: onClose) {
                    Color.clear
                        .frame(width: 60 * sx, height: 58 * sy)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .offset(x: 0, y: 28 * sy)
                .accessibilityLabel("閉じる")

                // Invisible tap targets over the frame's 「取り消し」/
                // 「やり直し」 (reference x ~931-980 / 981-1030, y 28-86).
                Button(action: { canvasController.undo() }) {
                    Color.clear
                        .frame(width: 49 * sx, height: 58 * sy)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .offset(x: 931 * sx, y: 28 * sy)
                .accessibilityLabel("取り消し")
                Button(action: { canvasController.redo() }) {
                    Color.clear
                        .frame(width: 49 * sx, height: 58 * sy)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .offset(x: 981 * sx, y: 28 * sy)
                .accessibilityLabel("やり直し")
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
}

// MARK: - Canvas (pasted image transform + freehand drawing)

/// Lets the SwiftUI frame buttons (取り消し / やり直し) reach the canvas.
final class ClassroomCanvasController {
    weak var view: ClassroomCanvasView?
    func undo() { view?.undoStroke() }
    func redo() { view?.redoStroke() }
}

struct ClassroomCanvasRepresentable: UIViewRepresentable {
    var image: UIImage?
    var controller: ClassroomCanvasController
    var onLongPress: () -> Void

    func makeUIView(context: Context) -> ClassroomCanvasView {
        let view = ClassroomCanvasView()
        view.onLongPress = onLongPress
        controller.view = view
        return view
    }

    func updateUIView(_ view: ClassroomCanvasView, context: Context) {
        view.onLongPress = onLongPress
        controller.view = view
        view.setImage(image)
    }
}

/// One stroke in *content* coordinates (the un-zoomed canvas space), so
/// it zooms/moves together with the pasted image instead of staying
/// behind on screen. `width` is also in content units: a line drawn at
/// 2pt on screen while zoomed keeps that proportion when zoom changes.
struct ClassroomStroke {
    var points: [CGPoint]
    var width: CGFloat
}

/// One-finger touch draws a thin smooth black line (like the original
/// 「書く」 pen); a simple tap leaves a dot. Two fingers pinch-zoom
/// (anchored at the fingers) and move the pasted image + drawing under
/// the frame. Long press asks for a new image.
final class ClassroomCanvasView: UIView, UIGestureRecognizerDelegate {
    var onLongPress: (() -> Void)?

    private let imageView = UIImageView()
    private var currentImage: UIImage?
    private var imageScale: CGFloat = 1
    private var imageOffset: CGPoint = .zero

    private var strokes: [ClassroomStroke] = []
    private var undoneStrokes: [ClassroomStroke] = []
    private var currentStroke: ClassroomStroke?
    private var drawingTouch: UITouch?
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
        // Explicitly non-opaque: this overlay sits above the pasted
        // image and must only paint the strokes themselves.
        strokeView.isOpaque = false
        strokeView.isUserInteractionEnabled = false
        addSubview(strokeView)

        let pinch = UIPinchGestureRecognizer(target: self, action: #selector(handlePinch(_:)))
        pinch.delegate = self
        pinch.cancelsTouchesInView = false
        addGestureRecognizer(pinch)

        let move = UIPanGestureRecognizer(target: self, action: #selector(handleMove(_:)))
        move.minimumNumberOfTouches = 2
        move.maximumNumberOfTouches = 2
        move.delegate = self
        move.cancelsTouchesInView = false
        addGestureRecognizer(move)

        let longPress = UILongPressGestureRecognizer(target: self, action: #selector(handleLongPress(_:)))
        longPress.minimumPressDuration = 0.55
        longPress.delegate = self
        longPress.cancelsTouchesInView = false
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
        refreshStrokes()
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        strokeView.frame = bounds
        layoutImage()
    }

    // MARK: Coordinate conversion (screen <-> content)

    private var canvasCenter: CGPoint { CGPoint(x: bounds.midX, y: bounds.midY) }

    private func contentPoint(fromScreen point: CGPoint) -> CGPoint {
        let c = canvasCenter
        return CGPoint(
            x: c.x + (point.x - c.x - imageOffset.x) / imageScale,
            y: c.y + (point.y - c.y - imageOffset.y) / imageScale
        )
    }

    private func refreshStrokes() {
        var all = strokes
        if let currentStroke = currentStroke { all.append(currentStroke) }
        strokeView.strokes = all
        strokeView.scale = imageScale
        strokeView.offset = imageOffset
        strokeView.setNeedsDisplay()
    }

    private func layoutImage() {
        guard currentImage != nil else {
            imageView.frame = .zero
            return
        }
        let base = bounds
        let w = base.width * imageScale
        let h = base.height * imageScale
        imageView.frame = CGRect(
            x: base.midX - w / 2 + imageOffset.x,
            y: base.midY - h / 2 + imageOffset.y,
            width: w, height: h
        )
    }

    private func applyTransform() {
        layoutImage()
        refreshStrokes()
    }

    // MARK: Undo / redo

    func undoStroke() {
        guard let last = strokes.popLast() else { return }
        undoneStrokes.append(last)
        refreshStrokes()
    }

    func redoStroke() {
        guard let stroke = undoneStrokes.popLast() else { return }
        strokes.append(stroke)
        refreshStrokes()
    }

    // MARK: Drawing touches (tap = dot, drag = line)

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {
        super.touchesBegan(touches, with: event)
        // A second finger means pinch/move: abandon the in-progress
        // stroke so zooming does not leave a stray line behind.
        if (event?.allTouches?.count ?? touches.count) > 1 {
            currentStroke = nil
            drawingTouch = nil
            refreshStrokes()
            return
        }
        guard drawingTouch == nil, let touch = touches.first else { return }
        drawingTouch = touch
        currentStroke = ClassroomStroke(
            points: [contentPoint(fromScreen: touch.location(in: self))],
            width: 2 / imageScale
        )
        refreshStrokes()
    }

    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent?) {
        super.touchesMoved(touches, with: event)
        guard let touch = drawingTouch, touches.contains(touch),
              var stroke = currentStroke else { return }
        // Coalesced touches keep fast strokes smooth.
        let samples = event?.coalescedTouches(for: touch) ?? [touch]
        for sample in samples {
            stroke.points.append(contentPoint(fromScreen: sample.location(in: self)))
        }
        currentStroke = stroke
        refreshStrokes()
    }

    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent?) {
        super.touchesEnded(touches, with: event)
        guard let touch = drawingTouch, touches.contains(touch) else { return }
        if let stroke = currentStroke, !stroke.points.isEmpty {
            // Even a single point is kept: a tap draws a dot.
            strokes.append(stroke)
            undoneStrokes.removeAll()
        }
        currentStroke = nil
        drawingTouch = nil
        refreshStrokes()
    }

    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent?) {
        super.touchesCancelled(touches, with: event)
        if let touch = drawingTouch, touches.contains(touch) {
            currentStroke = nil
            drawingTouch = nil
            refreshStrokes()
        }
    }

    // MARK: Pinch / move / long press

    @objc private func handlePinch(_ gesture: UIPinchGestureRecognizer) {
        guard gesture.state == .changed else { return }
        let anchor = gesture.location(in: self)
        let c = canvasCenter
        let oldScale = imageScale
        let newScale = min(max(oldScale * gesture.scale, 0.2), 8)
        gesture.scale = 1
        guard newScale != oldScale else { return }
        // Keep the content point under the fingers fixed on screen,
        // instead of zooming toward the image center.
        let ratio = newScale / oldScale
        imageOffset = CGPoint(
            x: (anchor.x - c.x) - (anchor.x - c.x - imageOffset.x) * ratio,
            y: (anchor.y - c.y) - (anchor.y - c.y - imageOffset.y) * ratio
        )
        imageScale = newScale
        applyTransform()
    }

    @objc private func handleMove(_ gesture: UIPanGestureRecognizer) {
        guard gesture.state == .changed else { return }
        let delta = gesture.translation(in: self)
        gesture.setTranslation(.zero, in: self)
        imageOffset.x += delta.x
        imageOffset.y += delta.y
        applyTransform()
    }

    @objc private func handleLongPress(_ gesture: UILongPressGestureRecognizer) {
        if gesture.state == .began {
            // A long press is for picking an image, not for drawing.
            currentStroke = nil
            drawingTouch = nil
            refreshStrokes()
            onLongPress?()
        }
    }

    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer,
                           shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool {
        // Pinch + two-finger move together.
        let pair = [gestureRecognizer, other]
        let hasPinch = pair.contains(where: { $0 is UIPinchGestureRecognizer })
        let hasTwoFingerPan = pair.contains(where: {
            ($0 as? UIPanGestureRecognizer)?.minimumNumberOfTouches == 2
        })
        return hasPinch && hasTwoFingerPan
    }
}

/// Transparent overlay that renders the freehand strokes in content
/// coordinates, transformed by the same scale/offset as the pasted
/// image: thin, smooth (quadratic through midpoints), black.
final class StrokeOverlayView: UIView {
    var strokes: [ClassroomStroke] = []
    var scale: CGFloat = 1
    var offset: CGPoint = .zero

    override func draw(_ rect: CGRect) {
        let c = CGPoint(x: bounds.midX, y: bounds.midY)
        func screen(_ p: CGPoint) -> CGPoint {
            CGPoint(x: c.x + (p.x - c.x) * scale + offset.x,
                    y: c.y + (p.y - c.y) * scale + offset.y)
        }
        UIColor.black.setStroke()
        UIColor.black.setFill()
        for stroke in strokes where !stroke.points.isEmpty {
            let width = max(stroke.width * scale, 0.5)
            if stroke.points.count == 1 {
                // Tap dot.
                let p = screen(stroke.points[0])
                let r = width / 2
                UIBezierPath(ovalIn: CGRect(x: p.x - r, y: p.y - r,
                                            width: width, height: width)).fill()
                continue
            }
            let pts = stroke.points.map(screen)
            let path = UIBezierPath()
            path.lineWidth = width
            path.lineCapStyle = .round
            path.lineJoinStyle = .round
            path.move(to: pts[0])
            for i in 1..<pts.count {
                let mid = CGPoint(x: (pts[i - 1].x + pts[i].x) / 2,
                                  y: (pts[i - 1].y + pts[i].y) / 2)
                path.addQuadCurve(to: mid, controlPoint: pts[i - 1])
            }
            path.addLine(to: pts[pts.count - 1])
            path.stroke()
        }
    }
}
