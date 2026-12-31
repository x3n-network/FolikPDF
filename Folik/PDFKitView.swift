import PDFKit
import SwiftUI

final class LayoutAwarePDFView: PDFView {
    var didLayout: (() -> Void)?

    override func layoutSubviews() {
        super.layoutSubviews()
        didLayout?()
    }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        didLayout?()
    }
}

struct PDFKitView: UIViewRepresentable {
    @ObservedObject var session: DocumentSession
    var isFullScreen = false
    var readingTapEnabled = false
    var onReadingTap: (() -> Void)? = nil
    #if DEBUG
    var probe: ReaderPDFProbe? = nil
    #endif

    func makeCoordinator() -> Coordinator {
        Coordinator(session: session)
    }

    func makeUIView(context: Context) -> PDFView {
        let pdfView = context.coordinator.pdfView
        pdfView.accessibilityIdentifier = "reader.pdf"
        pdfView.document = session.document
        context.coordinator.startObserving()
        #if DEBUG
        probe?.view = pdfView
        #endif
        return pdfView
    }

    func updateUIView(_ pdfView: PDFView, context: Context) {
        if pdfView.document !== session.document {
            pdfView.document = session.document
            pdfView.autoScales = true
        }

        context.coordinator.updateFullScreen(isFullScreen)
        context.coordinator.readingTapEnabled = readingTapEnabled
        context.coordinator.onReadingTap = onReadingTap
        context.coordinator.updateDrawingState()

        if let command = session.command, command.id != context.coordinator.lastCommandID {
            context.coordinator.lastCommandID = command.id
            context.coordinator.perform(command.action)
        }
    }

    static func dismantleUIView(_ uiView: PDFView, coordinator: Coordinator) {
        coordinator.stopObserving()
    }

    @MainActor
    final class Coordinator: NSObject, UIGestureRecognizerDelegate {
        let pdfView = LayoutAwarePDFView()
        private var pendingRestore: (pageIndex: Int, layout: ReaderLayout)?
        private var isRestoreScheduled = false
        var lastCommandID: UUID?

        private let session: DocumentSession
        private var isObserving = false
        private var scrollOffsetObservation: NSKeyValueObservation?
        private var isPageReportScheduled = false
        private var isSelectionReportScheduled = false
        private var drawingPage: PDFPage?
        private var drawingPoints: [CGPoint] = []
        private var previewPath: UIBezierPath?
        private let previewLayer = CAShapeLayer()
        private let authoredFormFieldLayer = CAShapeLayer()
        private var fillLayers: [FillHighlight: CAShapeLayer] = [:]
        private var fillStates: [String: FillHighlight] = [:]
        private let annotationSelectionLayer = CAShapeLayer()
        private let resizeHandleLayer = CAShapeLayer()
        private let formAlignmentLayer = CAShapeLayer()
        private var transformStartPoint: CGPoint?
        private var transformStartBounds: CGRect?
        private var transformStartFont: UIFont?
        private var isResizingAnnotation = false
        private var isFullScreen = false
        var readingTapEnabled = false
        var onReadingTap: (() -> Void)?
        private lazy var readingTap = UITapGestureRecognizer(target: self, action: #selector(handleReadingTap))
        private lazy var inkGesture = UIPanGestureRecognizer(target: self, action: #selector(handleInkGesture(_:)))
        private lazy var placementTap = UITapGestureRecognizer(target: self, action: #selector(handlePlacementTap(_:)))
        private lazy var annotationSelectionTap = UITapGestureRecognizer(target: self, action: #selector(handleAnnotationSelectionTap(_:)))
        private lazy var annotationTransformPan = UIPanGestureRecognizer(target: self, action: #selector(handleAnnotationTransformPan(_:)))

        init(session: DocumentSession) {
            self.session = session
            super.init()
            pdfView.didLayout = { [weak self] in
                self?.restoreAfterLayout()
                self?.updateAnnotationSelectionOverlay()
            }
            pdfView.backgroundColor = FolikTheme.readerCanvasUIColor
            pdfView.clipsToBounds = true
            pdfView.autoScales = true
            pdfView.displayMode = .singlePageContinuous
            pdfView.displayDirection = .vertical
            pdfView.displaysPageBreaks = true
            pdfView.pageShadowsEnabled = true
            inkGesture.maximumNumberOfTouches = 1
            inkGesture.allowedTouchTypes = [
                NSNumber(value: UITouch.TouchType.direct.rawValue),
                NSNumber(value: UITouch.TouchType.pencil.rawValue)
            ]
            inkGesture.cancelsTouchesInView = true
            inkGesture.delegate = self
            inkGesture.isEnabled = false
            pdfView.addGestureRecognizer(inkGesture)
            placementTap.cancelsTouchesInView = true
            placementTap.delegate = self
            placementTap.isEnabled = false
            pdfView.addGestureRecognizer(placementTap)
            annotationSelectionTap.cancelsTouchesInView = true
            annotationSelectionTap.delegate = self
            annotationSelectionTap.isEnabled = false
            pdfView.addGestureRecognizer(annotationSelectionTap)
            readingTap.cancelsTouchesInView = false
            readingTap.delaysTouchesBegan = false
            readingTap.delaysTouchesEnded = false
            readingTap.delegate = self
            readingTap.isEnabled = false
            pdfView.addGestureRecognizer(readingTap)
            annotationTransformPan.maximumNumberOfTouches = 1
            annotationTransformPan.cancelsTouchesInView = true
            annotationTransformPan.delegate = self
            annotationTransformPan.isEnabled = false
            pdfView.addGestureRecognizer(annotationTransformPan)
            previewLayer.fillColor = UIColor.clear.cgColor
            previewLayer.lineCap = .round
            previewLayer.lineJoin = .round
            pdfView.layer.addSublayer(previewLayer)
            authoredFormFieldLayer.fillColor = FolikTheme.annotationBlue.withAlphaComponent(0.06).cgColor
            authoredFormFieldLayer.strokeColor = FolikTheme.annotationBlue.cgColor
            authoredFormFieldLayer.lineWidth = 1.5
            pdfView.layer.addSublayer(authoredFormFieldLayer)
            // Only layers, never a UIView or recognizer over PDFKit widgets.
            for status in FillHighlight.allCases {
                let layer = CAShapeLayer()
                layer.name = "fill.\(status.rawValue)"
                layer.strokeColor = status.color.cgColor
                layer.fillColor = status.color.withAlphaComponent(0.11).cgColor
                layer.lineWidth = status == .required ? 2.5 : 1.5
                layer.lineCap = .round
                layer.lineDashPattern = status.dash.map { NSNumber(value: Double($0)) }
                layer.isHidden = true
                pdfView.layer.addSublayer(layer)
                fillLayers[status] = layer
            }
            annotationSelectionLayer.fillColor = UIColor.clear.cgColor
            annotationSelectionLayer.strokeColor = FolikTheme.annotationBlue.cgColor
            annotationSelectionLayer.lineWidth = 2
            annotationSelectionLayer.lineDashPattern = [6, 4]
            annotationSelectionLayer.isHidden = true
            pdfView.layer.addSublayer(annotationSelectionLayer)
            resizeHandleLayer.fillColor = FolikTheme.annotationBlue.cgColor
            resizeHandleLayer.strokeColor = UIColor.white.cgColor
            resizeHandleLayer.lineWidth = 2
            resizeHandleLayer.isHidden = true
            pdfView.layer.addSublayer(resizeHandleLayer)
            formAlignmentLayer.strokeColor = UIColor.systemOrange.cgColor
            formAlignmentLayer.fillColor = UIColor.clear.cgColor
            formAlignmentLayer.lineWidth = 1
            formAlignmentLayer.lineDashPattern = [4, 4]
            pdfView.layer.addSublayer(formAlignmentLayer)
        }

        func startObserving() {
            guard !isObserving else { return }
            isObserving = true
            session.commitPendingEdits = { [weak self] in self?.pdfView.endEditing(true) }
            let center = NotificationCenter.default
            center.addObserver(self, selector: #selector(pageChanged), name: .PDFViewPageChanged, object: pdfView)
            center.addObserver(self, selector: #selector(viewportChanged), name: .PDFViewScaleChanged, object: pdfView)
            center.addObserver(self, selector: #selector(selectionChanged), name: .PDFViewSelectionChanged, object: pdfView)
            center.addObserver(self, selector: #selector(formAnnotationHit), name: .PDFViewAnnotationHit, object: pdfView)
            center.addObserver(self, selector: #selector(formTextChanged), name: UITextField.textDidChangeNotification, object: nil)
            center.addObserver(self, selector: #selector(formTextChanged), name: UITextField.textDidEndEditingNotification, object: nil)
            if let scrollView = findScrollView(in: pdfView) {
                scrollView.panGestureRecognizer.addTarget(self, action: #selector(viewportGestureChanged(_:)))
                scrollView.pinchGestureRecognizer?.addTarget(self, action: #selector(viewportGestureChanged(_:)))
                scrollOffsetObservation = scrollView.observe(\.contentOffset, options: [.new]) { [weak self] _, _ in
                    MainActor.assumeIsolated {
                        self?.updateAnnotationSelectionOverlay()
                    }
                }
            }
        }

        func stopObserving() {
            pdfView.endEditing(true)
            session.commitPendingEdits = nil
            pendingRestore = nil
            scrollOffsetObservation?.invalidate()
            scrollOffsetObservation = nil
            if let scrollView = findScrollView(in: pdfView) {
                scrollView.panGestureRecognizer.removeTarget(self, action: #selector(viewportGestureChanged(_:)))
                scrollView.pinchGestureRecognizer?.removeTarget(self, action: #selector(viewportGestureChanged(_:)))
            }
            NotificationCenter.default.removeObserver(self)
            isObserving = false
        }

        func updateFullScreen(_ requested: Bool) {
            guard requested != isFullScreen else { return }
            isFullScreen = requested
            guard pendingRestore == nil, let scrollView = findScrollView(in: pdfView),
                  let page = pdfView.currentPage else { return }
            let offset = scrollView.contentOffset
            let scale = pdfView.scaleFactor
            DispatchQueue.main.async { [weak self] in
                guard let self, self.isObserving, self.isFullScreen == requested,
                      page.document === self.pdfView.document else { return }
                self.pdfView.superview?.layoutIfNeeded()
                self.pdfView.layoutIfNeeded()
                if abs(self.pdfView.scaleFactor - scale) > 0.001 {
                    self.pdfView.autoScales = false
                    self.pdfView.scaleFactor = scale
                    self.pdfView.layoutIfNeeded()
                }
                if self.pdfView.currentPage !== page { self.pdfView.go(to: page) }
                guard let scroll = self.findScrollView(in: self.pdfView) else { return }
                let inset = scroll.adjustedContentInset
                let maxX = max(-inset.left, scroll.contentSize.width - scroll.bounds.width + inset.right)
                let maxY = max(-inset.top, scroll.contentSize.height - scroll.bounds.height + inset.bottom)
                scroll.setContentOffset(CGPoint(x: min(maxX, max(-inset.left, offset.x)),
                                                y: min(maxY, max(-inset.top, offset.y))), animated: false)
                self.pageChanged()
            }
        }

        func updateDrawingState() {
            // Resolve logical groups once per model refresh, not on every scroll tick.
            fillStates = session.showsFillHighlights && session.formMode == .fill && session.canFillForms && !session.isLocked
                ? FillHighlight.states(for: session.formFields) : [:]
            previewLayer.frame = CGRect(origin: .zero, size: pdfView.bounds.size)
            inkGesture.isEnabled = session.isDrawingEnabled
            placementTap.isEnabled = session.isPlacementActive
            annotationSelectionTap.isEnabled = session.isAnnotationEditingEnabled
            annotationTransformPan.isEnabled = session.isAnnotationEditingEnabled
            readingTap.isEnabled = readingTapEnabled && !placementTap.isEnabled &&
                !annotationSelectionTap.isEnabled && !inkGesture.isEnabled
            let allowsDocumentGestures = !session.isDrawingEnabled && (!session.isAnnotationEditingEnabled || session.isFormLayoutEditingEnabled)
            if let scrollView = findScrollView(in: pdfView) {
                scrollView.panGestureRecognizer.require(toFail: annotationTransformPan)
                scrollView.isScrollEnabled = allowsDocumentGestures
                scrollView.pinchGestureRecognizer?.isEnabled = allowsDocumentGestures
            }
            if !session.isDrawingEnabled { resetDrawingPreview() }
            updateAnnotationSelectionOverlay()
        }

        private func updateAuthoredFormFieldOverlay() {
            authoredFormFieldLayer.frame = CGRect(origin: .zero, size: pdfView.bounds.size)
            let path = UIBezierPath()
            var highlights: [FillHighlight: UIBezierPath] = [:]
            for field in session.formFields {
                let status = field.isEditable ? fillStates[field.logicalID] : nil
                guard status != nil || field.isAuthoredByFolik,
                      field.annotation.shouldDisplay,
                      let page = pdfView.document?.page(at: field.pageIndex) else { continue }
                let viewBounds = annotationViewBounds(field.annotation, on: page)
                guard viewBounds.intersects(pdfView.bounds.insetBy(dx: -20, dy: -20)) else { continue }
                let outline = UIBezierPath(roundedRect: viewBounds, cornerRadius: 3)
                if let status {
                    if highlights[status] == nil { highlights[status] = UIBezierPath() }
                    highlights[status]?.append(outline)
                } else {
                    path.append(outline)
                }
            }
            // PDFKit can temporarily omit a widget's native border after focus or while its
            // tiled page view is being recycled. Keep our non-interactive outline visible in
            // both Build and Fill so the field does not appear to vanish.
            authoredFormFieldLayer.fillColor = session.formMode == .build
                ? FolikTheme.annotationBlue.withAlphaComponent(0.06).cgColor
                : UIColor.clear.cgColor
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            for (status, layer) in fillLayers {
                layer.frame = authoredFormFieldLayer.frame
                layer.path = highlights[status]?.cgPath
                layer.isHidden = layer.path == nil
            }
            authoredFormFieldLayer.path = path.cgPath
            authoredFormFieldLayer.isHidden = path.isEmpty
            CATransaction.commit()
        }

        func gestureRecognizer(
            _ gestureRecognizer: UIGestureRecognizer,
            shouldRecognizeSimultaneouslyWith otherGestureRecognizer: UIGestureRecognizer
        ) -> Bool {
            gestureRecognizer === readingTap || otherGestureRecognizer === readingTap
        }

        func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer,
                               shouldRequireFailureOf otherGestureRecognizer: UIGestureRecognizer) -> Bool {
            // PDFKit can recreate its internal views and recognizers when the layout changes.
            gestureRecognizer === readingTap && (otherGestureRecognizer as? UITapGestureRecognizer)?.numberOfTapsRequired == 2
        }

        func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
            guard gestureRecognizer === readingTap else { return true }
            // Check at touch-down, before PDFKit's own tap can clear a text selection.
            guard !UIAccessibility.isVoiceOverRunning, !UIAccessibility.isSwitchControlRunning,
                  pdfView.currentSelection?.string?.isEmpty != false,
                  findScrollView(in: pdfView)?.isDecelerating != true else { return false }
            var hitView = touch.view
            while let view = hitView, view !== pdfView {
                if view is UIControl || view is UITextView { return false }
                hitView = view.superview
            }
            return isUnannotatedPagePoint(touch.location(in: pdfView))
        }

        func isUnannotatedPagePoint(_ location: CGPoint) -> Bool {
            guard let page = pdfView.page(for: location, nearest: false) else { return false }
            let point = pdfView.convert(location, to: page)
            return page.bounds(for: pdfView.displayBox).contains(point) &&
                !page.annotations.contains { $0.bounds.standardized.contains(point) }
        }

        @objc private func handleReadingTap() {
            guard readingTap.isEnabled, pdfView.currentSelection?.string?.isEmpty != false,
                  isUnannotatedPagePoint(readingTap.location(in: pdfView)) else { return }
            onReadingTap?()
        }

        func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
            guard gestureRecognizer === annotationTransformPan else { return true }
            let location = gestureRecognizer.location(in: pdfView)
            if
                session.selectedAnnotationCanMove,
                let selected = session.selectedAnnotation,
                let page = pdfView.document?.page(at: selected.pageIndex)
            {
                let viewBounds = annotationViewBounds(selected.annotation, on: page)
                if viewBounds.insetBy(dx: -18, dy: -18).contains(location)
                    || resizeHandleHitArea().contains(location) {
                    return true
                }
            }

            guard
                let document = pdfView.document,
                let page = pdfView.page(for: location, nearest: false)
            else { return false }
            let pagePoint = pdfView.convert(location, to: page)
            guard let annotation = page.annotations.reversed().first(where: {
                session.canMoveAnnotation($0) && $0.bounds.insetBy(dx: -8, dy: -8).contains(pagePoint)
            }) else { return false }

            session.selectAnnotation(annotation, pageIndex: document.index(for: page), navigate: false)
            updateAnnotationSelectionOverlay()
            return true
        }

        @objc private func handleInkGesture(_ gesture: UIPanGestureRecognizer) {
            let viewPoint = gesture.location(in: pdfView)
            switch gesture.state {
            case .began:
                guard let page = pdfView.page(for: viewPoint, nearest: false) else { return }
                drawingPage = page
                drawingPoints = [pdfView.convert(viewPoint, to: page)]
                let path = UIBezierPath()
                path.move(to: viewPoint)
                previewPath = path
                previewLayer.strokeColor = session.inkColor.uiColor.cgColor
                previewLayer.lineWidth = session.inkLineWidth
                previewLayer.path = path.cgPath
            case .changed:
                guard let page = drawingPage, let previewPath else { return }
                drawingPoints.append(pdfView.convert(viewPoint, to: page))
                previewPath.addLine(to: viewPoint)
                previewLayer.path = previewPath.cgPath
            case .ended:
                guard let document = pdfView.document, let page = drawingPage else {
                    resetDrawingPreview()
                    return
                }
                drawingPoints.append(pdfView.convert(viewPoint, to: page))
                let pageIndex = document.index(for: page)
                let points = drawingPoints
                resetDrawingPreview()
                session.addInkAnnotation(pageIndex: pageIndex, points: points)
            case .cancelled, .failed:
                resetDrawingPreview()
            default:
                break
            }
        }

        @objc private func handlePlacementTap(_ gesture: UITapGestureRecognizer) {
            guard gesture.state == .ended, let document = pdfView.document else { return }
            let viewPoint = gesture.location(in: pdfView)
            guard let page = pdfView.page(for: viewPoint, nearest: false) else { return }
            session.placeAnnotation(
                pageIndex: document.index(for: page),
                point: pdfView.convert(viewPoint, to: page)
            )
            UIImpactFeedbackGenerator(style: .light).impactOccurred()
        }

        @objc private func handleAnnotationSelectionTap(_ gesture: UITapGestureRecognizer) {
            guard gesture.state == .ended, let document = pdfView.document else { return }
            let viewPoint = gesture.location(in: pdfView)
            guard let page = pdfView.page(for: viewPoint, nearest: false) else {
                session.clearSelectedAnnotation()
                updateAnnotationSelectionOverlay()
                return
            }
            let pagePoint = pdfView.convert(viewPoint, to: page)
            let annotation = page.annotations.reversed().first {
                session.canMoveAnnotation($0) && $0.bounds.insetBy(dx: -8, dy: -8).contains(pagePoint)
            }
            if let annotation {
                session.selectAnnotation(annotation, pageIndex: document.index(for: page), navigate: false)
            } else {
                session.clearSelectedAnnotation()
            }
            updateAnnotationSelectionOverlay()
        }

        @objc private func handleAnnotationTransformPan(_ gesture: UIPanGestureRecognizer) {
            guard
                let selected = session.selectedAnnotation,
                let page = pdfView.document?.page(at: selected.pageIndex)
            else { return }
            let viewPoint = gesture.location(in: pdfView)
            let pagePoint = pdfView.convert(viewPoint, to: page)

            switch gesture.state {
            case .began:
                transformStartBounds = selected.annotation.bounds
                transformStartFont = session.selectedHasFittingText ? selected.annotation.font : nil
                // A pan begins after the finger has moved. Hit-test the original touch,
                // not the point that crossed the recognition threshold.
                let translation = gesture.translation(in: pdfView)
                let origin = CGPoint(x: viewPoint.x - translation.x, y: viewPoint.y - translation.y)
                transformStartPoint = session.isFormLayoutEditingEnabled ? pdfView.convert(origin, to: page) : pagePoint
                let bounds = annotationViewBounds(selected.annotation, on: page)
                let center = CGPoint(x: bounds.midX, y: bounds.midY)
                let handle = resizeHandleHitArea()
                let nearerHandle = hypot(origin.x - handle.midX, origin.y - handle.midY)
                    < hypot(origin.x - center.x, origin.y - center.y)
                isResizingAnnotation = session.selectedAnnotationCanResize && handle.contains(origin) && nearerHandle
            case .changed, .ended:
                guard let startPoint = transformStartPoint, let startBounds = transformStartBounds else { return }
                let delta = CGPoint(x: pagePoint.x - startPoint.x, y: pagePoint.y - startPoint.y)
                let proposedBounds: CGRect
                if isResizingAnnotation {
                    // The visible handle is always bottom-right, even when the page is rotated.
                    let viewBounds = pdfView.convert(startBounds, from: page).standardized
                    let startViewPoint = pdfView.convert(startPoint, from: page)
                    let minimumSide = session.minimumAnnotationSide * pdfView.scaleFactor
                    let resizedViewBounds = CGRect(
                        x: viewBounds.minX,
                        y: viewBounds.minY,
                        width: max(minimumSide, viewBounds.width + viewPoint.x - startViewPoint.x),
                        height: max(minimumSide, viewBounds.height + viewPoint.y - startViewPoint.y)
                    )
                    proposedBounds = pdfView.convert(resizedViewBounds, to: page).standardized
                } else {
                    proposedBounds = startBounds.offsetBy(dx: delta.x, dy: delta.y)
                }
                selected.annotation.bounds = session.clampedBounds(
                    isResizingAnnotation ? proposedBounds : session.alignedFormBounds(proposedBounds, excluding: selected.annotation, on: page),
                    on: page,
                    minimumSize: isResizingAnnotation
                        ? CGSize(width: session.minimumAnnotationSide, height: session.minimumAnnotationSide)
                        : CGSize(width: 1, height: 1)
                )
                if isResizingAnnotation, let font = transformStartFont {
                    selected.annotation.font = font
                    if selected.annotation.bounds.size != startBounds.size { session.previewTextBoxResize() }
                }
                updateAnnotationSelectionOverlay()
                updateFormAlignmentGuides(on: page, selected: selected.annotation)
                if gesture.state == .ended {
                    formAlignmentLayer.path = nil
                    session.commitSelectedAnnotationTransform(from: startBounds, originalFont: transformStartFont)
                    resetAnnotationTransform()
                    updateAnnotationSelectionOverlay()
                }
            case .cancelled, .failed:
                formAlignmentLayer.path = nil
                if let startBounds = transformStartBounds {
                    selected.annotation.bounds = startBounds
                    if let font = transformStartFont { selected.annotation.font = font }
                }
                resetAnnotationTransform()
                updateAnnotationSelectionOverlay()
            default:
                break
            }
        }

        private func updateFormAlignmentGuides(on page: PDFPage, selected: PDFAnnotation) {
            guard session.isFormLayoutEditingEnabled, !isResizingAnnotation else { formAlignmentLayer.path = nil; return }
            formAlignmentLayer.frame = CGRect(origin: .zero, size: pdfView.bounds.size)
            let path = UIBezierPath()
            let bounds = selected.bounds
            for other in page.annotations where other !== selected && other.type?.lowercased() == "widget" {
                for (x, otherX) in [(bounds.minX, other.bounds.minX), (bounds.maxX, other.bounds.maxX)] where abs(x - otherX) < 0.5 {
                    path.move(to: pdfView.convert(CGPoint(x: x, y: min(bounds.minY, other.bounds.minY)), from: page))
                    path.addLine(to: pdfView.convert(CGPoint(x: x, y: max(bounds.maxY, other.bounds.maxY)), from: page))
                }
                for (y, otherY) in [(bounds.minY, other.bounds.minY), (bounds.maxY, other.bounds.maxY)] where abs(y - otherY) < 0.5 {
                    path.move(to: pdfView.convert(CGPoint(x: min(bounds.minX, other.bounds.minX), y: y), from: page))
                    path.addLine(to: pdfView.convert(CGPoint(x: max(bounds.maxX, other.bounds.maxX), y: y), from: page))
                }
            }
            formAlignmentLayer.path = path.cgPath
        }

        private func updateAnnotationSelectionOverlay() {
            if !session.isFormLayoutEditingEnabled || session.selectedAnnotation == nil { formAlignmentLayer.path = nil }
            updateAuthoredFormFieldOverlay()
            let overlayFrame = CGRect(origin: .zero, size: pdfView.bounds.size)
            annotationSelectionLayer.frame = overlayFrame
            resizeHandleLayer.frame = overlayFrame
            guard
                session.isAnnotationEditingEnabled,
                let selected = session.selectedAnnotation,
                let page = pdfView.document?.page(at: selected.pageIndex)
            else {
                annotationSelectionLayer.isHidden = true
                resizeHandleLayer.isHidden = true
                return
            }
            let viewBounds = annotationViewBounds(selected.annotation, on: page)
            annotationSelectionLayer.path = UIBezierPath(roundedRect: viewBounds.insetBy(dx: -3, dy: -3), cornerRadius: 5).cgPath
            annotationSelectionLayer.isHidden = false
            if session.selectedAnnotationCanResize {
                // Keep the center available for moving even at fit-page zoom.
                let offset = session.minimumAnnotationSide < 32 ? max(0, 24 - max(viewBounds.width, viewBounds.height) / 2) : 0
                let handleBounds = CGRect(x: viewBounds.maxX - 8 + offset, y: viewBounds.maxY - 8 + offset,
                                          width: 16, height: 16)
                resizeHandleLayer.path = UIBezierPath(roundedRect: handleBounds, cornerRadius: 4).cgPath
                resizeHandleLayer.isHidden = false
            } else {
                resizeHandleLayer.isHidden = true
            }
        }

        private func resizeHandleHitArea() -> CGRect {
            guard let path = resizeHandleLayer.path else { return .null }
            return path.boundingBox.insetBy(dx: -14, dy: -14)
        }

        private func annotationViewBounds(_ annotation: PDFAnnotation, on page: PDFPage) -> CGRect {
            pdfView.convert(annotation.bounds, from: page).standardized
        }

        private func resetAnnotationTransform() {
            transformStartPoint = nil
            transformStartBounds = nil
            transformStartFont = nil
            isResizingAnnotation = false
        }

        private func resetDrawingPreview() {
            drawingPage = nil
            drawingPoints = []
            previewPath = nil
            previewLayer.path = nil
        }

        private func findScrollView(in view: UIView) -> UIScrollView? {
            if let scrollView = view as? UIScrollView { return scrollView }
            for subview in view.subviews {
                if let scrollView = findScrollView(in: subview) { return scrollView }
            }
            return nil
        }

        @objc private func pageChanged() {
            guard pendingRestore == nil, !isPageReportScheduled else { return }
            isPageReportScheduled = true
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                self.isPageReportScheduled = false
                guard self.pendingRestore == nil, self.isObserving else { return }
                self.session.reportPage(self.pdfView.currentPage)
            }
        }

        @objc private func viewportChanged() {
            updateAnnotationSelectionOverlay()
        }

        @objc private func viewportGestureChanged(_ gesture: UIGestureRecognizer) {
            guard gesture.state != .possible else { return }
            updateAnnotationSelectionOverlay()
        }

        @objc private func selectionChanged() {
            guard !isSelectionReportScheduled else { return }
            isSelectionReportScheduled = true
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                self.isSelectionReportScheduled = false
                self.session.reportSelection(self.pdfView.currentSelection)
            }
        }

        @objc private func formAnnotationHit() {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.12) { [weak self] in
                self?.session.noteFormEditing()
            }
        }

        @objc private func formTextChanged(_ notification: Notification) {
            guard let field = notification.object as? UIView, field.isDescendant(of: pdfView) else { return }
            session.noteFormEditing()
        }

        func perform(_ action: PDFReaderCommand.Action) {
            switch action {
            case .goToPage(let index):
                if let page = pdfView.document?.page(at: index) { pdfView.go(to: page) }
            case .goToSelection(let selection):
                pdfView.highlightedSelections = [selection]
                pdfView.setCurrentSelection(selection, animate: true)
                pdfView.go(to: selection)
            case .goToDestination(let destination):
                pdfView.go(to: destination)
            case .goToAnnotation(let annotation, let pageIndex):
                if let page = pdfView.document?.page(at: pageIndex) {
                    pdfView.go(to: annotation.bounds.insetBy(dx: -18, dy: -18), on: page)
                    updateAnnotationSelectionOverlay()
                }
            case .previousPage:
                pdfView.goToPreviousPage(nil)
            case .nextPage:
                pdfView.goToNextPage(nil)
            case .fitPage:
                pdfView.autoScales = true
            case .setLayout(let layout):
                setLayout(layout, returningTo: pdfView.currentPage)
            case .restore(let pageIndex, let layout):
                pendingRestore = (pageIndex, layout)
                restoreAfterLayout()
            case .save:
                pdfView.endEditing(true)
                DispatchQueue.main.async { [weak self] in
                    self?.session.noteFormEditing()
                    self?.session.persistChanges()
                }
            }
        }

        private func restoreAfterLayout() {
            guard pendingRestore != nil, !isRestoreScheduled,
                  pdfView.window != nil, pdfView.bounds.width > 0, pdfView.bounds.height > 0 else { return }
            isRestoreScheduled = true
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                self.isRestoreScheduled = false
                guard self.isObserving, let restore = self.pendingRestore,
                      self.pdfView.window != nil else { return }
                self.pdfView.layoutIfNeeded()
                self.setLayout(restore.layout, returningTo: self.pdfView.document?.page(at: restore.pageIndex))
                self.pendingRestore = nil
                self.pageChanged()
            }
        }

        private func setLayout(_ layout: ReaderLayout, returningTo currentPage: PDFPage?) {
                switch layout {
                case .continuous:
                    pdfView.displayMode = .singlePageContinuous
                    pdfView.displayDirection = .vertical
                case .singlePage:
                    pdfView.displayMode = .singlePage
                    pdfView.displayDirection = .horizontal
                case .twoUp:
                    pdfView.displayMode = .twoUpContinuous
                    pdfView.displayDirection = .vertical
                }
                pdfView.autoScales = true
                pdfView.layoutDocumentView()
                if let currentPage { pdfView.go(to: currentPage) }
        }
    }
}
