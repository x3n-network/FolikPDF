import PDFKit
import XCTest
@testable import Folik

@MainActor
final class FieldGuideTests: XCTestCase {
    private func fixture() throws -> DocumentSession {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".pdf")
        addTeardownBlock { try FileManager.default.removeItem(at: url) }
        let data = UIGraphicsPDFRenderer(bounds: CGRect(x: 0, y: 0, width: 612, height: 792)).pdfData { $0.beginPage() }
        let pdf = try XCTUnwrap(PDFDocument(data: data))
        for i in 0...2 {
            let rect = CGRect(x: 50 + i * 100, y: 500 - i * 80, width: 90, height: 30)
            let widget = PDFAnnotation(bounds: rect, forType: .widget, withProperties: nil)
            widget.fieldName = "Field \(i)"
            widget.widgetFieldType = .text
            if i == 1 { widget.setValue(NSNumber(value: 2), forAnnotationKey: .widgetFieldFlags) }
            if i == 2 { widget.widgetStringValue = "Answer" }
            pdf.page(at: 0)?.addAnnotation(widget)
        }
        XCTAssertTrue(pdf.write(to: url))
        return DocumentSession(item: LibraryDocument(url: url, pageCount: 1, fileSize: Int64(data.count), modifiedAt: Date()))
    }

    private func canvas(_ session: DocumentSession) -> PDFKitView.Coordinator {
        let coordinator = PDFKitView.Coordinator(session: session)
        let view = coordinator.pdfView
        view.frame = CGRect(x: 0, y: 0, width: 612, height: 792)
        view.document = session.document
        view.layoutIfNeeded()
        coordinator.updateDrawingState()
        return coordinator
    }

    func testHighlightsArePassiveAndFollowCompletion() throws {
        let session = try fixture()
        let coordinator = canvas(session)
        let view = coordinator.pdfView
        let page = try XCTUnwrap(view.document?.page(at: 0))
        let fields = session.formFields.sorted { $0.annotation.bounds.minX < $1.annotation.bounds.minX }
        XCTAssertEqual(fields.count, 3)
        let point = view.convert(CGPoint(x: 95, y: 515), from: page)
        let target = view.hitTest(point, with: nil)
        let saved = try Data(contentsOf: session.item.url)
        func visible() -> Set<String> {
            Set((view.layer.sublayers ?? []).compactMap { layer in
                guard let name = layer.name, name.hasPrefix("fill."), !layer.isHidden,
                      let path = (layer as? CAShapeLayer)?.path, !path.isEmpty else { return nil }
                return name
            })
        }
        XCTAssertTrue(visible().isEmpty)
        session.showsFillHighlights = true
        coordinator.updateDrawingState()
        XCTAssertEqual(visible(), ["fill.unanswered", "fill.required", "fill.filled"])
        XCTAssertTrue(view.hitTest(point, with: nil) === target)
        XCTAssertEqual(page.annotations.count, 3)
        XCTAssertFalse(session.isModified)
        XCTAssertEqual(try Data(contentsOf: session.item.url), saved)
        XCTAssertTrue(session.setFillFieldValue(fieldID: fields[1].id, value: "Done"))
        coordinator.updateDrawingState()
        XCTAssertEqual(visible(), ["fill.unanswered", "fill.filled"])
        session.setFormMode(.build)
        coordinator.updateDrawingState()
        XCTAssertTrue(visible().isEmpty)
        session.setFormMode(.fill)
        session.showsFillHighlights = false
        coordinator.updateDrawingState()
        XCTAssertTrue(visible().isEmpty)
    }

    func testBuildPanUsesOriginalTouchAndClearsGuideOnCancel() throws {
        let session = try fixture()
        let page = try XCTUnwrap(session.document?.page(at: 0))
        let field = try XCTUnwrap(page.annotations.min { $0.bounds.minX < $1.bounds.minX })
        let original = field.bounds
        let near = original.offsetBy(dx: 94, dy: -73)
        XCTAssertEqual(session.alignedFormBounds(near, excluding: field, on: page), near)
        session.setFormMode(.build)
        session.beginFormLayoutEditing()
        session.selectAnnotation(field, pageIndex: 0)
        let coordinator = canvas(session)
        let view = coordinator.pdfView
        let pan = GuidePan()
        let start = CGPoint(x: original.midX, y: original.midY)
        func send(_ state: UIGestureRecognizer.State, dx: CGFloat) {
            pan.phase = state
            pan.point = view.convert(CGPoint(x: start.x + dx, y: start.y), from: page)
            pan.offset = CGPoint(x: pan.point.x - view.convert(start, from: page).x, y: 0)
            _ = coordinator.perform(NSSelectorFromString("handleAnnotationTransformPan:"), with: pan)
        }
        send(.began, dx: 14)
        send(.changed, dx: 94)
        XCTAssertEqual(field.bounds.minX, 150, accuracy: 0.01)
        let guide = try XCTUnwrap(view.layer.sublayers?.compactMap { $0 as? CAShapeLayer }.last)
        XCTAssertFalse(guide.path?.isEmpty ?? true)
        send(.cancelled, dx: 94)
        XCTAssertEqual(field.bounds, original)
        XCTAssertNil(guide.path)
        XCTAssertFalse(session.isModified)
    }
}

private final class GuidePan: UIPanGestureRecognizer {
    var phase: UIGestureRecognizer.State = .possible
    var point = CGPoint.zero
    var offset = CGPoint.zero
    override var state: UIGestureRecognizer.State {
        get { phase }
        set { phase = newValue }
    }
    override func location(in view: UIView?) -> CGPoint { point }
    override func translation(in view: UIView?) -> CGPoint { offset }
}
