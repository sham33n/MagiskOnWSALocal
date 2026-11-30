import PDFKit
import SwiftUI
import UIKit
import UIKit.UIGestureRecognizerSubclass

/// Tracks a single touch from down to up and records every (coalesced) point.
final class StrokeGestureRecognizer: UIGestureRecognizer {
    private(set) var points: [CGPoint] = []
    private var trackedTouch: UITouch?

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent) {
        if trackedTouch != nil { return }
        guard touches.count == 1, let touch = touches.first else {
            if state == .possible { state = .failed }
            return
        }
        trackedTouch = touch
        points = [touch.location(in: view)]
        state = .began
    }

    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent) {
        guard let touch = trackedTouch, touches.contains(touch) else { return }
        let samples = event.coalescedTouches(for: touch) ?? [touch]
        points.append(contentsOf: samples.map { $0.location(in: view) })
        state = .changed
    }

    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent) {
        guard let touch = trackedTouch, touches.contains(touch) else { return }
        points.append(touch.location(in: view))
        state = .ended
    }

    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent) {
        guard let touch = trackedTouch, touches.contains(touch) else { return }
        state = .cancelled
    }

    override func reset() {
        super.reset()
        points = []
        trackedTouch = nil
    }
}

struct PDFKitView: UIViewRepresentable {
    @ObservedObject var model: EditorModel

    func makeCoordinator() -> Coordinator {
        Coordinator(model: model)
    }

    func makeUIView(context: Context) -> PDFView {
        let view = PDFView()
        view.autoScales = true
        view.displayMode = model.displayMode
        view.displayDirection = model.displayDirection
        view.pageShadowsEnabled = true
        view.pageBreakMargins = UIEdgeInsets(top: 8, left: 8, bottom: 8, right: 8)
        view.backgroundColor = .secondarySystemBackground
        view.document = model.document
        model.pdfView = view
        context.coordinator.attach(to: view)
        return view
    }

    func updateUIView(_ view: PDFView, context: Context) {
        if view.document !== model.document {
            view.document = model.document
        }
        if view.displayMode != model.displayMode {
            view.displayMode = model.displayMode
            view.autoScales = true
        }
        if view.displayDirection != model.displayDirection {
            view.displayDirection = model.displayDirection
            view.autoScales = true
        }
        if view.displaysAsBook != model.displaysAsBook {
            view.displaysAsBook = model.displaysAsBook
        }
        context.coordinator.configure(tool: model.tool, pencilOnly: model.pencilOnly)
    }

    final class Coordinator: NSObject, UIGestureRecognizerDelegate, UIPencilInteractionDelegate {
        let model: EditorModel
        weak var pdfView: PDFView?

        private let stroke = StrokeGestureRecognizer()
        private let tap = UITapGestureRecognizer()
        private let preview = CAShapeLayer()

        private var moving: PDFAnnotation?
        private var movingPage: PDFPage?
        private var moveStartBounds: CGRect = .zero
        private var moveStartPoint: CGPoint = .zero

        init(model: EditorModel) {
            self.model = model
        }

        func attach(to view: PDFView) {
            pdfView = view

            stroke.addTarget(self, action: #selector(handleStroke(_:)))
            stroke.delegate = self
            stroke.isEnabled = false
            view.addGestureRecognizer(stroke)

            tap.addTarget(self, action: #selector(handleTap(_:)))
            tap.delegate = self
            tap.isEnabled = false
            view.addGestureRecognizer(tap)

            preview.fillColor = nil
            preview.lineCap = .round
            preview.lineJoin = .round
            preview.zPosition = 1000
            view.layer.addSublayer(preview)

            let pencil = UIPencilInteraction()
            pencil.delegate = self
            view.addInteraction(pencil)

            let center = NotificationCenter.default
            center.addObserver(self, selector: #selector(pageChanged), name: .PDFViewPageChanged, object: view)
            center.addObserver(self, selector: #selector(selectionChanged), name: .PDFViewSelectionChanged, object: view)
        }

        deinit {
            NotificationCenter.default.removeObserver(self)
        }

        private var scrollView: UIScrollView? {
            guard let view = pdfView else { return nil }
            return Self.findScrollView(in: view)
        }

        private static func findScrollView(in view: UIView) -> UIScrollView? {
            for subview in view.subviews {
                if let scroll = subview as? UIScrollView { return scroll }
                if let nested = findScrollView(in: subview) { return nested }
            }
            return nil
        }

        func configure(tool: EditorTool, pencilOnly: Bool) {
            let pencilTypes = [NSNumber(value: UITouch.TouchType.pencil.rawValue)]
            let fingerTypes = [NSNumber(value: UITouch.TouchType.direct.rawValue)]
            let allTypes = fingerTypes + pencilTypes

            stroke.isEnabled = tool.isDragTool
            tap.isEnabled = tool.isTapTool
            stroke.allowedTouchTypes = (pencilOnly && tool != .move) ? pencilTypes : allTypes

            if let scroll = scrollView {
                let pencilDraws = tool.isDragTool && pencilOnly && tool != .move
                scroll.isScrollEnabled = !tool.isDragTool || pencilDraws
                scroll.panGestureRecognizer.allowedTouchTypes = pencilDraws ? fingerTypes : allTypes
            }
        }

        // MARK: Notifications

        @objc private func pageChanged() {
            guard let view = pdfView, let doc = view.document, let page = view.currentPage else { return }
            let index = doc.index(for: page)
            DispatchQueue.main.async { [weak self] in
                guard let self, self.model.currentPageIndex != index else { return }
                self.model.currentPageIndex = index
            }
        }

        @objc private func selectionChanged() {
            let hasText = !(pdfView?.currentSelection?.string ?? "").isEmpty
            DispatchQueue.main.async { [weak self] in
                guard let self, self.model.hasTextSelection != hasText else { return }
                self.model.hasTextSelection = hasText
            }
        }

        // MARK: Gesture delegate

        func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldBeRequiredToFailBy other: UIGestureRecognizer) -> Bool {
            // Our placement tap wins over PDFView's own taps (link following, popups, etc.).
            gestureRecognizer === tap && other is UITapGestureRecognizer && other !== tap
        }

        // MARK: Apple Pencil double-tap

        func pencilInteractionDidTap(_ interaction: UIPencilInteraction) {
            model.togglePencilEraser()
        }

        // MARK: Helpers

        private func pageAndPoint(for viewPoint: CGPoint) -> (PDFPage, CGPoint)? {
            guard let view = pdfView, let page = view.page(for: viewPoint, nearest: true) else { return nil }
            return (page, view.convert(viewPoint, to: page))
        }

        private func clearPreview() {
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            preview.path = nil
            CATransaction.commit()
        }

        private func setPreview(_ path: UIBezierPath, color: UIColor, width: CGFloat, fill: UIColor? = nil, dashed: Bool = false) {
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            preview.path = path.cgPath
            preview.strokeColor = color.cgColor
            preview.fillColor = fill?.cgColor
            preview.lineWidth = width
            preview.lineDashPattern = dashed ? [6, 4] : nil
            CATransaction.commit()
        }

        // MARK: Stroke handling

        @objc private func handleStroke(_ gesture: StrokeGestureRecognizer) {
            guard let view = pdfView else { return }
            switch model.tool {
            case .pen, .highlighter:
                handleInk(gesture, in: view)
            case .rectangle, .ellipse, .line, .arrow, .redact:
                handleShape(gesture, in: view)
            case .move:
                handleMove(gesture, in: view)
            default:
                break
            }
        }

        private func handleInk(_ gesture: StrokeGestureRecognizer, in view: PDFView) {
            switch gesture.state {
            case .began, .changed:
                let highlighter = model.tool == .highlighter
                let color = highlighter
                    ? model.uiColor.withAlphaComponent(0.35)
                    : model.uiColor.withAlphaComponent(CGFloat(model.opacity))
                setPreview(
                    EditorModel.smoothPath(gesture.points),
                    color: color,
                    width: model.effectiveLineWidth * view.scaleFactor
                )
            case .ended:
                clearPreview()
                guard let first = gesture.points.first, let page = view.page(for: first, nearest: true) else { return }
                let points = gesture.points.map { view.convert($0, to: page) }
                model.addInk(points: points, on: page)
            default:
                clearPreview()
            }
        }

        private func handleShape(_ gesture: StrokeGestureRecognizer, in view: PDFView) {
            guard let start = gesture.points.first, let end = gesture.points.last else {
                clearPreview()
                return
            }
            switch gesture.state {
            case .began, .changed:
                let rect = CGRect(x: min(start.x, end.x), y: min(start.y, end.y), width: abs(end.x - start.x), height: abs(end.y - start.y))
                let path: UIBezierPath
                switch model.tool {
                case .ellipse:
                    path = UIBezierPath(ovalIn: rect)
                case .line, .arrow:
                    path = UIBezierPath()
                    path.move(to: start)
                    path.addLine(to: end)
                default:
                    path = UIBezierPath(rect: rect)
                }
                if model.tool == .redact {
                    setPreview(path, color: .black, width: 1, fill: UIColor.black.withAlphaComponent(0.6), dashed: true)
                } else {
                    setPreview(path, color: model.uiColor, width: model.lineWidth * view.scaleFactor)
                }
            case .ended:
                clearPreview()
                guard let page = view.page(for: start, nearest: true) else { return }
                model.addShape(from: view.convert(start, to: page), to: view.convert(end, to: page), on: page)
            default:
                clearPreview()
            }
        }

        private func handleMove(_ gesture: StrokeGestureRecognizer, in view: PDFView) {
            guard let current = gesture.points.last else { return }
            switch gesture.state {
            case .began:
                guard let hit = pageAndPoint(for: current) else { return }
                let (page, point) = hit
                if let annotation = page.annotation(at: point), annotation.isUserEditable {
                    moving = annotation
                    movingPage = page
                    moveStartBounds = annotation.bounds
                    moveStartPoint = point
                    model.selectedAnnotation = annotation
                    model.selectedAnnotationPage = page
                } else {
                    moving = nil
                    model.selectedAnnotation = nil
                    model.selectedAnnotationPage = nil
                }
            case .changed:
                guard let annotation = moving, let page = movingPage else { return }
                let point = view.convert(current, to: page)
                annotation.bounds = moveStartBounds.offsetBy(dx: point.x - moveStartPoint.x, dy: point.y - moveStartPoint.y)
            case .ended:
                guard let annotation = moving else { return }
                let finalBounds = annotation.bounds
                if finalBounds != moveStartBounds {
                    model.setBounds(annotation, from: moveStartBounds, to: finalBounds)
                }
                moving = nil
            default:
                if let annotation = moving { annotation.bounds = moveStartBounds }
                moving = nil
            }
        }

        // MARK: Tap handling

        @objc private func handleTap(_ gesture: UITapGestureRecognizer) {
            guard gesture.state == .ended, let view = pdfView else { return }
            guard let hit = pageAndPoint(for: gesture.location(in: view)) else { return }
            let (page, point) = hit
            switch model.tool {
            case .text:
                model.requestFreeText(at: point, on: page)
            case .note:
                model.requestNote(at: point, on: page)
            case .signature:
                if let image = model.signatureImage {
                    model.placeImage(image, at: point, on: page, width: 180, actionName: "Add Signature")
                } else {
                    model.showSignaturePicker = true
                }
            case .image:
                if let image = model.pendingImage {
                    model.placeImage(image, at: point, on: page, width: 260, actionName: "Add Image")
                    model.pendingImage = nil
                    model.tool = .move
                    model.showToast("Drag to position • use the toolbar to resize")
                }
            case .eraser:
                if let annotation = page.annotation(at: point), annotation.isUserEditable {
                    model.removeAnnotation(annotation, from: page, actionName: "Erase")
                }
            default:
                break
            }
        }
    }
}
