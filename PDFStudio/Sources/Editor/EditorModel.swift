import PDFKit
import SwiftUI
import UIKit

enum EditorTool: String, CaseIterable, Identifiable {
    case select, pen, highlighter, eraser, text, note, rectangle, ellipse, line, arrow, signature, image, redact, move

    var id: String { rawValue }

    var title: String {
        switch self {
        case .select: return "Select & Fill Forms"
        case .pen: return "Pen"
        case .highlighter: return "Highlighter"
        case .eraser: return "Eraser"
        case .text: return "Text Box"
        case .note: return "Sticky Note"
        case .rectangle: return "Rectangle"
        case .ellipse: return "Ellipse"
        case .line: return "Line"
        case .arrow: return "Arrow"
        case .signature: return "Signature"
        case .image: return "Image"
        case .redact: return "Redact"
        case .move: return "Move & Edit Annotations"
        }
    }

    var symbol: String {
        switch self {
        case .select: return "hand.point.up.left"
        case .pen: return "pencil.tip"
        case .highlighter: return "highlighter"
        case .eraser: return "eraser"
        case .text: return "textformat"
        case .note: return "note.text"
        case .rectangle: return "rectangle"
        case .ellipse: return "circle"
        case .line: return "line.diagonal"
        case .arrow: return "arrow.up.right"
        case .signature: return "signature"
        case .image: return "photo"
        case .redact: return "eye.slash"
        case .move: return "arrow.up.and.down.and.arrow.left.and.right"
        }
    }

    /// Tools driven by dragging on the page.
    var isDragTool: Bool {
        switch self {
        case .pen, .highlighter, .rectangle, .ellipse, .line, .arrow, .redact, .move: return true
        default: return false
        }
    }

    /// Tools driven by a single tap on the page.
    var isTapTool: Bool {
        switch self {
        case .text, .note, .signature, .image, .eraser: return true
        default: return false
        }
    }
}

struct PageItem: Identifiable {
    let page: PDFPage
    let index: Int
    var id: ObjectIdentifier { ObjectIdentifier(page) }
}

enum TextRequestKind {
    case freeText(page: PDFPage, point: CGPoint)
    case note(page: PDFPage, point: CGPoint)
    case edit(annotation: PDFAnnotation)
}

struct TextRequest: Identifiable {
    let id = UUID()
    let kind: TextRequestKind
    let initialText: String
}

final class EditorModel: ObservableObject {
    let fileURL: URL
    let title: String

    @Published private(set) var document: PDFDocument?
    @Published var loadError: String?
    @Published var needsPassword = false

    @Published var tool: EditorTool = .select {
        didSet {
            if tool != .move { selectedAnnotation = nil }
            if oldValue != .eraser && tool == .eraser { toolBeforeEraser = oldValue }
        }
    }
    @Published var color: Color = .red
    @Published var lineWidth: CGFloat = 3
    @Published var opacity: Double = 1
    @Published var fontSize: CGFloat = 18
    @Published var fillShapes = false
    @Published var pencilOnly = false

    @Published var displayMode: PDFDisplayMode = .singlePageContinuous
    @Published var displayDirection: PDFDisplayDirection = .vertical
    @Published var displaysAsBook = false

    @Published private(set) var isDirty = false
    @Published private(set) var canUndo = false
    @Published private(set) var canRedo = false
    @Published private(set) var pageRevision = 0
    @Published private(set) var annotationRevision = 0
    @Published var currentPageIndex = 0
    @Published private(set) var pageCount = 0
    @Published var hasTextSelection = false
    @Published var selectedAnnotation: PDFAnnotation?
    @Published var selectedAnnotationPage: PDFPage?

    @Published var signatureImage: UIImage?
    @Published var pendingImage: UIImage?
    @Published var textRequest: TextRequest?
    @Published var showSignaturePicker = false
    @Published var toast: String?
    @Published var bookmarks: [Int] = []

    let undoManager = UndoManager()
    weak var pdfView: PDFView?
    private var lockedDocument: PDFDocument?
    private var toolBeforeEraser: EditorTool = .pen
    private var toastWork: DispatchWorkItem?

    init(url: URL) {
        fileURL = url
        title = url.deletingPathExtension().lastPathComponent
        undoManager.levelsOfUndo = 100
        bookmarks = UserDefaults.standard.array(forKey: bookmarkKey) as? [Int] ?? []
        load()
    }

    // MARK: - Loading

    private func load() {
        // Load into memory so the file can be safely replaced when saving.
        guard let data = try? Data(contentsOf: fileURL), let doc = PDFDocument(data: data) else {
            loadError = "This file couldn't be opened as a PDF."
            return
        }
        if doc.isLocked {
            lockedDocument = doc
            needsPassword = true
        } else {
            install(doc)
        }
    }

    func unlock(with password: String) -> Bool {
        guard let doc = lockedDocument else { return false }
        if doc.unlock(withPassword: password) {
            lockedDocument = nil
            needsPassword = false
            install(doc)
            return true
        }
        return false
    }

    private func install(_ doc: PDFDocument) {
        document = doc
        pageCount = doc.pageCount
    }

    var uiColor: UIColor { UIColor(color) }

    var effectiveLineWidth: CGFloat {
        tool == .highlighter ? lineWidth * 5 : lineWidth
    }

    var pageItems: [PageItem] {
        guard let doc = document else { return [] }
        return (0..<doc.pageCount).compactMap { index in
            doc.page(at: index).map { PageItem(page: $0, index: index) }
        }
    }

    private func allPages() -> [PDFPage] {
        pageItems.map(\.page)
    }

    // MARK: - State helpers

    func showToast(_ message: String) {
        toastWork?.cancel()
        toast = message
        let work = DispatchWorkItem { [weak self] in self?.toast = nil }
        toastWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.2, execute: work)
    }

    private func refreshUndoState() {
        canUndo = undoManager.canUndo
        canRedo = undoManager.canRedo
    }

    private func annotationsChanged() {
        isDirty = true
        annotationRevision += 1
        refreshUndoState()
    }

    private func pagesChanged() {
        isDirty = true
        pageRevision += 1
        pageCount = document?.pageCount ?? 0
        currentPageIndex = min(currentPageIndex, max(0, pageCount - 1))
        refreshUndoState()
    }

    func undo() {
        guard undoManager.canUndo else { return }
        undoManager.undo()
        refreshUndoState()
    }

    func redo() {
        guard undoManager.canRedo else { return }
        undoManager.redo()
        refreshUndoState()
    }

    func togglePencilEraser() {
        tool = (tool == .eraser) ? toolBeforeEraser : .eraser
    }

    // MARK: - Navigation

    func goToPage(_ index: Int) {
        guard let page = document?.page(at: index) else { return }
        pdfView?.go(to: page)
        currentPageIndex = index
    }

    private var bookmarkKey: String { "bookmarks." + fileURL.lastPathComponent }

    func toggleBookmark() {
        if let position = bookmarks.firstIndex(of: currentPageIndex) {
            bookmarks.remove(at: position)
            showToast("Bookmark removed")
        } else {
            bookmarks.append(currentPageIndex)
            bookmarks.sort()
            showToast("Page \(currentPageIndex + 1) bookmarked")
        }
        UserDefaults.standard.set(bookmarks, forKey: bookmarkKey)
    }

    // MARK: - Annotation primitives (undoable)

    func addAnnotation(_ annotation: PDFAnnotation, to page: PDFPage, actionName: String = "Add Annotation") {
        page.addAnnotation(annotation)
        undoManager.registerUndo(withTarget: self) { model in
            model.removeAnnotation(annotation, from: page, actionName: actionName)
        }
        undoManager.setActionName(actionName)
        annotationsChanged()
    }

    func removeAnnotation(_ annotation: PDFAnnotation, from page: PDFPage, actionName: String = "Delete Annotation") {
        page.removeAnnotation(annotation)
        undoManager.registerUndo(withTarget: self) { model in
            model.addAnnotation(annotation, to: page, actionName: actionName)
        }
        undoManager.setActionName(actionName)
        if selectedAnnotation === annotation {
            selectedAnnotation = nil
            selectedAnnotationPage = nil
        }
        annotationsChanged()
    }

    func setBounds(_ annotation: PDFAnnotation, from old: CGRect, to new: CGRect, actionName: String = "Move") {
        annotation.bounds = new
        undoManager.registerUndo(withTarget: self) { model in
            model.setBounds(annotation, from: new, to: old, actionName: actionName)
        }
        undoManager.setActionName(actionName)
        refreshAnnotationDisplay(annotation)
        annotationsChanged()
    }

    private func setColor(_ annotation: PDFAnnotation, to newColor: UIColor) {
        let old = annotation.isFreeText ? (annotation.fontColor ?? .black) : annotation.color
        if annotation.isFreeText {
            annotation.fontColor = newColor
        } else {
            annotation.color = newColor
            if annotation.interiorColor != nil && !(annotation is RedactionAnnotation) {
                annotation.interiorColor = newColor.withAlphaComponent(0.25)
            }
        }
        undoManager.registerUndo(withTarget: self) { model in
            model.setColor(annotation, to: old)
        }
        undoManager.setActionName("Change Color")
        refreshAnnotationDisplay(annotation)
        annotationsChanged()
    }

    private func setContents(_ annotation: PDFAnnotation, text: String, bounds: CGRect) {
        let oldText = annotation.contents ?? ""
        let oldBounds = annotation.bounds
        annotation.contents = text
        annotation.bounds = bounds
        undoManager.registerUndo(withTarget: self) { model in
            model.setContents(annotation, text: oldText, bounds: oldBounds)
        }
        undoManager.setActionName("Edit Text")
        refreshAnnotationDisplay(annotation)
        annotationsChanged()
    }

    /// Forces PDFView to redraw an annotation after an in-place change.
    private func refreshAnnotationDisplay(_ annotation: PDFAnnotation) {
        guard let page = annotation.page else { return }
        page.removeAnnotation(annotation)
        page.addAnnotation(annotation)
    }

    // MARK: - Creating annotations

    func addInk(points: [CGPoint], on page: PDFPage) {
        guard let first = points.first else { return }
        var pts = points
        if pts.count == 1 { pts.append(CGPoint(x: first.x + 0.5, y: first.y + 0.5)) }

        let highlighter = tool == .highlighter
        let width = effectiveLineWidth
        let xs = pts.map(\.x), ys = pts.map(\.y)
        let rect = CGRect(x: xs.min()!, y: ys.min()!, width: xs.max()! - xs.min()!, height: ys.max()! - ys.min()!)
        let bounds = rect.insetBy(dx: -width, dy: -width)

        let local = pts.map { CGPoint(x: $0.x - bounds.minX, y: $0.y - bounds.minY) }
        let path = Self.smoothPath(local)
        path.lineWidth = width
        path.lineCapStyle = .round
        path.lineJoinStyle = .round

        let annotation = PDFAnnotation(bounds: bounds, forType: .ink, withProperties: nil)
        annotation.add(path)
        let border = PDFBorder()
        border.lineWidth = width
        annotation.border = border
        annotation.color = highlighter
            ? uiColor.withAlphaComponent(0.35)
            : uiColor.withAlphaComponent(CGFloat(opacity))
        addAnnotation(annotation, to: page, actionName: highlighter ? "Highlight" : "Draw")
    }

    static func smoothPath(_ points: [CGPoint]) -> UIBezierPath {
        let path = UIBezierPath()
        guard let first = points.first else { return path }
        path.move(to: first)
        if points.count < 3 {
            points.dropFirst().forEach { path.addLine(to: $0) }
            return path
        }
        for index in 1..<points.count {
            let previous = points[index - 1]
            let current = points[index]
            let mid = CGPoint(x: (previous.x + current.x) / 2, y: (previous.y + current.y) / 2)
            path.addQuadCurve(to: mid, controlPoint: previous)
        }
        path.addLine(to: points[points.count - 1])
        return path
    }

    func addShape(from start: CGPoint, to end: CGPoint, on page: PDFPage) {
        let rect = CGRect(
            x: min(start.x, end.x), y: min(start.y, end.y),
            width: abs(end.x - start.x), height: abs(end.y - start.y)
        )
        let color = uiColor.withAlphaComponent(CGFloat(opacity))
        let border = PDFBorder()
        border.lineWidth = lineWidth

        switch tool {
        case .rectangle, .ellipse:
            guard rect.width > 3, rect.height > 3 else { return }
            let annotation = PDFAnnotation(bounds: rect, forType: tool == .rectangle ? .square : .circle, withProperties: nil)
            annotation.color = color
            annotation.border = border
            if fillShapes { annotation.interiorColor = color.withAlphaComponent(0.25) }
            addAnnotation(annotation, to: page, actionName: "Add Shape")
        case .line, .arrow:
            guard hypot(end.x - start.x, end.y - start.y) > 4 else { return }
            let pad = lineWidth * 4 + 8
            let bounds = rect.insetBy(dx: -pad, dy: -pad)
            let annotation = PDFAnnotation(bounds: bounds, forType: .line, withProperties: nil)
            annotation.startPoint = CGPoint(x: start.x - bounds.minX, y: start.y - bounds.minY)
            annotation.endPoint = CGPoint(x: end.x - bounds.minX, y: end.y - bounds.minY)
            annotation.startLineStyle = .none
            annotation.endLineStyle = tool == .arrow ? .openArrow : .none
            annotation.color = color
            annotation.border = border
            addAnnotation(annotation, to: page, actionName: tool == .arrow ? "Add Arrow" : "Add Line")
        case .redact:
            guard rect.width > 2, rect.height > 2 else { return }
            addAnnotation(RedactionAnnotation(bounds: rect), to: page, actionName: "Redact")
            showToast("Redacted content is permanently removed when you save")
        default:
            break
        }
    }

    func requestFreeText(at point: CGPoint, on page: PDFPage) {
        textRequest = TextRequest(kind: .freeText(page: page, point: point), initialText: "")
    }

    func requestNote(at point: CGPoint, on page: PDFPage) {
        textRequest = TextRequest(kind: .note(page: page, point: point), initialText: "")
    }

    func requestEditSelectedText() {
        guard let annotation = selectedAnnotation, annotation.isTextBased else { return }
        textRequest = TextRequest(kind: .edit(annotation: annotation), initialText: annotation.contents ?? "")
    }

    private func freeTextBounds(for text: String, font: UIFont, origin: CGPoint) -> CGRect {
        let size = (text as NSString).boundingRect(
            with: CGSize(width: 420, height: CGFloat.greatestFiniteMagnitude),
            options: [.usesLineFragmentOrigin, .usesFontLeading],
            attributes: [.font: font],
            context: nil
        ).size
        let width = ceil(size.width) + 14
        let height = ceil(size.height) + 10
        // `origin` is the top-left corner in page space (y grows upwards).
        return CGRect(x: origin.x, y: origin.y - height, width: width, height: height)
    }

    func completeTextRequest(_ request: TextRequest, text: String, fontSize: CGFloat) {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        self.fontSize = fontSize
        switch request.kind {
        case let .freeText(page, point):
            let font = UIFont.systemFont(ofSize: fontSize)
            let annotation = PDFAnnotation(
                bounds: freeTextBounds(for: trimmed, font: font, origin: point),
                forType: .freeText,
                withProperties: nil
            )
            annotation.contents = trimmed
            annotation.font = font
            annotation.fontColor = uiColor
            annotation.color = .clear
            let border = PDFBorder()
            border.lineWidth = 0
            annotation.border = border
            addAnnotation(annotation, to: page, actionName: "Add Text")
        case let .note(page, point):
            let annotation = PDFAnnotation(
                bounds: CGRect(x: point.x - 12, y: point.y - 12, width: 24, height: 24),
                forType: .text,
                withProperties: nil
            )
            annotation.contents = trimmed
            annotation.iconType = .comment
            annotation.color = uiColor
            addAnnotation(annotation, to: page, actionName: "Add Note")
        case let .edit(annotation):
            var bounds = annotation.bounds
            if annotation.isFreeText {
                let font = annotation.font ?? UIFont.systemFont(ofSize: fontSize)
                bounds = freeTextBounds(for: trimmed, font: font, origin: CGPoint(x: bounds.minX, y: bounds.maxY))
            }
            setContents(annotation, text: trimmed, bounds: bounds)
        }
    }

    func placeImage(_ image: UIImage, at point: CGPoint, on page: PDFPage, width preferredWidth: CGFloat, actionName: String) {
        let pageBounds = page.bounds(for: .cropBox)
        let width = min(preferredWidth, pageBounds.width * 0.8)
        let aspect = image.size.height / max(image.size.width, 1)
        let size = CGSize(width: width, height: width * aspect)
        let rect = CGRect(x: point.x - size.width / 2, y: point.y - size.height / 2, width: size.width, height: size.height)
        let annotation = ImageStampAnnotation(image: image, bounds: rect)
        addAnnotation(annotation, to: page, actionName: actionName)
        selectedAnnotation = annotation
        selectedAnnotationPage = page
    }

    func markupSelection(_ subtype: PDFAnnotationSubtype) {
        guard let view = pdfView, let selection = view.currentSelection else { return }
        var added = 0
        undoManager.beginUndoGrouping()
        for line in selection.selectionsByLine() {
            for page in line.pages {
                let bounds = line.bounds(for: page)
                guard bounds.width > 0, bounds.height > 0 else { continue }
                let annotation = PDFAnnotation(bounds: bounds, forType: subtype, withProperties: nil)
                annotation.color = subtype == .highlight ? uiColor.withAlphaComponent(0.4) : uiColor
                annotation.quadrilateralPoints = [
                    NSValue(cgPoint: CGPoint(x: 0, y: bounds.height)),
                    NSValue(cgPoint: CGPoint(x: bounds.width, y: bounds.height)),
                    NSValue(cgPoint: CGPoint(x: 0, y: 0)),
                    NSValue(cgPoint: CGPoint(x: bounds.width, y: 0))
                ]
                addAnnotation(annotation, to: page, actionName: "Markup")
                added += 1
            }
        }
        undoManager.endUndoGrouping()
        view.clearSelection()
        hasTextSelection = false
        refreshUndoState()
        if added == 0 { showToast("Select some text first") }
    }

    func copySelection() {
        guard let text = pdfView?.currentSelection?.string, !text.isEmpty else { return }
        UIPasteboard.general.string = text
        showToast("Copied")
    }

    // MARK: - Selected annotation inspector

    func deleteSelectedAnnotation() {
        guard let annotation = selectedAnnotation, let page = annotation.page ?? selectedAnnotationPage else { return }
        removeAnnotation(annotation, from: page)
    }

    func recolorSelectedAnnotation() {
        guard let annotation = selectedAnnotation, !(annotation is ImageStampAnnotation), !(annotation is RedactionAnnotation) else { return }
        setColor(annotation, to: uiColor)
    }

    func scaleSelectedAnnotation(by factor: CGFloat) {
        guard let annotation = selectedAnnotation, annotation.isResizable else { return }
        let old = annotation.bounds
        let newSize = CGSize(width: max(8, old.width * factor), height: max(8, old.height * factor))
        let new = CGRect(x: old.midX - newSize.width / 2, y: old.midY - newSize.height / 2, width: newSize.width, height: newSize.height)
        if annotation.isFreeText, let font = annotation.font {
            annotation.font = font.withSize(max(6, font.pointSize * factor))
        }
        setBounds(annotation, from: old, to: new, actionName: "Resize")
    }

    func bringSelectedToFront() {
        guard let annotation = selectedAnnotation, let page = annotation.page else { return }
        refreshAnnotationDisplay(annotation)
        _ = page
        annotationsChanged()
    }

    // MARK: - Page operations (undoable)

    /// Makes the document contain exactly `newPages`, in that order.
    func setPages(_ newPages: [PDFPage], actionName: String) {
        guard let doc = document, !newPages.isEmpty else { return }
        let oldPages = allPages()
        let wanted = Set(newPages.map { ObjectIdentifier($0) })

        for index in stride(from: doc.pageCount - 1, through: 0, by: -1) {
            if let page = doc.page(at: index), !wanted.contains(ObjectIdentifier(page)) {
                doc.removePage(at: index)
            }
        }
        for (target, page) in newPages.enumerated() {
            let current = allPages().firstIndex { $0 === page }
            if let current {
                if current != target { doc.exchangePage(at: current, withPageAt: target) }
            } else {
                doc.insert(page, at: min(target, doc.pageCount))
            }
        }
        undoManager.registerUndo(withTarget: self) { model in
            model.setPages(oldPages, actionName: actionName)
        }
        undoManager.setActionName(actionName)
        pagesChanged()
    }

    func rotatePages(_ ids: Set<ObjectIdentifier>, by degrees: Int) {
        let pages = allPages().filter { ids.contains(ObjectIdentifier($0)) }
        guard !pages.isEmpty else { return }
        for page in pages {
            page.rotation = ((page.rotation + degrees) % 360 + 360) % 360
        }
        undoManager.registerUndo(withTarget: self) { model in
            model.rotatePages(ids, by: -degrees)
        }
        undoManager.setActionName("Rotate")
        pagesChanged()
    }

    func rotateCurrentPage(by degrees: Int) {
        guard let page = document?.page(at: currentPageIndex) else { return }
        rotatePages([ObjectIdentifier(page)], by: degrees)
    }

    func deletePages(_ ids: Set<ObjectIdentifier>) {
        let remaining = allPages().filter { !ids.contains(ObjectIdentifier($0)) }
        guard !remaining.isEmpty else {
            showToast("A PDF needs at least one page")
            return
        }
        setPages(remaining, actionName: "Delete Pages")
    }

    func duplicatePages(_ ids: Set<ObjectIdentifier>) {
        var result: [PDFPage] = []
        for page in allPages() {
            result.append(page)
            if ids.contains(ObjectIdentifier(page)), let copy = page.copy() as? PDFPage {
                result.append(copy)
            }
        }
        setPages(result, actionName: "Duplicate Pages")
    }

    func movePages(fromOffsets source: IndexSet, toOffset destination: Int) {
        var pages = allPages()
        pages.move(fromOffsets: source, toOffset: destination)
        setPages(pages, actionName: "Reorder Pages")
    }

    func insertBlankPage(after index: Int) {
        var pages = allPages()
        let reference = document?.page(at: max(0, min(index, pageCount - 1)))
        let size = reference?.bounds(for: .mediaBox).size ?? PDFUtilities.a4
        let position = min(index + 1, pages.count)
        pages.insert(PDFUtilities.blankPage(size: size), at: position)
        setPages(pages, actionName: "Insert Page")
        goToPage(position)
    }

    func insertPages(from url: URL, after index: Int) {
        let accessing = url.startAccessingSecurityScopedResource()
        defer { if accessing { url.stopAccessingSecurityScopedResource() } }
        guard let data = try? Data(contentsOf: url), let source = PDFDocument(data: data) else {
            showToast("Couldn't read that PDF")
            return
        }
        guard !source.isLocked else {
            showToast("That PDF is password-protected")
            return
        }
        var inserted: [PDFPage] = []
        for i in 0..<source.pageCount {
            if let page = source.page(at: i)?.copy() as? PDFPage { inserted.append(page) }
        }
        var pages = allPages()
        let position = min(index + 1, pages.count)
        pages.insert(contentsOf: inserted, at: position)
        setPages(pages, actionName: "Insert Pages")
        showToast("Inserted \(inserted.count) page(s)")
    }

    func extractPages(_ ids: Set<ObjectIdentifier>) -> PDFDocument? {
        let output = PDFDocument()
        for page in allPages() where ids.contains(ObjectIdentifier(page)) {
            if let copy = page.copy() as? PDFPage {
                output.insert(copy, at: output.pageCount)
            }
        }
        return output.pageCount > 0 ? output : nil
    }

    // MARK: - Whole-document transforms (not undoable)

    func applyWatermark(text: String, color: UIColor, opacity: Double, size: CGFloat) {
        guard let doc = document, !text.isEmpty else { return }
        for index in 0..<doc.pageCount {
            PDFUtilities.replacePage(at: index, in: doc, rasterize: false, keep: { _ in true }) { _, rect in
                guard let ctx = UIGraphicsGetCurrentContext() else { return }
                let attributes: [NSAttributedString.Key: Any] = [
                    .font: UIFont.boldSystemFont(ofSize: size),
                    .foregroundColor: color.withAlphaComponent(CGFloat(opacity))
                ]
                let string = text as NSString
                let textSize = string.size(withAttributes: attributes)
                ctx.translateBy(x: rect.midX, y: rect.midY)
                ctx.rotate(by: -atan2(rect.height, rect.width))
                string.draw(at: CGPoint(x: -textSize.width / 2, y: -textSize.height / 2), withAttributes: attributes)
            }
        }
        finishDocumentTransform("Watermark added")
    }

    func applyPageNumbers(format: String, position: Int, size: CGFloat) {
        guard let doc = document else { return }
        let total = doc.pageCount
        for index in 0..<total {
            let label = format
                .replacingOccurrences(of: "{n}", with: "\(index + 1)")
                .replacingOccurrences(of: "{total}", with: "\(total)")
            PDFUtilities.replacePage(at: index, in: doc, rasterize: false, keep: { _ in true }) { _, rect in
                let paragraph = NSMutableParagraphStyle()
                paragraph.alignment = position == 0 ? .left : (position == 1 ? .center : .right)
                let attributes: [NSAttributedString.Key: Any] = [
                    .font: UIFont.systemFont(ofSize: size),
                    .foregroundColor: UIColor.darkGray,
                    .paragraphStyle: paragraph
                ]
                let box = CGRect(x: 36, y: rect.height - 24 - size * 1.4, width: rect.width - 72, height: size * 1.6)
                (label as NSString).draw(in: box, withAttributes: attributes)
            }
        }
        finishDocumentTransform("Page numbers added")
    }

    private func finishDocumentTransform(_ message: String) {
        undoManager.removeAllActions()
        selectedAnnotation = nil
        pagesChanged()
        annotationsChanged()
        showToast(message)
    }

    // MARK: - Metadata

    func metadata() -> [String: String] {
        let attributes = document?.documentAttributes ?? [:]
        func value(_ key: PDFDocumentAttribute) -> String { attributes[key] as? String ?? "" }
        return [
            "title": value(.titleAttribute),
            "author": value(.authorAttribute),
            "subject": value(.subjectAttribute),
            "keywords": (attributes[PDFDocumentAttribute.keywordsAttribute] as? [String])?.joined(separator: ", ")
                ?? (attributes[PDFDocumentAttribute.keywordsAttribute] as? String ?? "")
        ]
    }

    func setMetadata(title: String, author: String, subject: String, keywords: String) {
        guard let doc = document else { return }
        var attributes = doc.documentAttributes ?? [:]
        attributes[PDFDocumentAttribute.titleAttribute] = title
        attributes[PDFDocumentAttribute.authorAttribute] = author
        attributes[PDFDocumentAttribute.subjectAttribute] = subject
        attributes[PDFDocumentAttribute.keywordsAttribute] = keywords
            .split(separator: ",")
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
        doc.documentAttributes = attributes
        isDirty = true
        showToast("Document info updated")
    }

    // MARK: - Saving & exporting

    @discardableResult
    func save() -> Bool {
        guard let doc = document else { return false }
        if PDFUtilities.bakeSpecialAnnotations(in: doc) {
            undoManager.removeAllActions()
            selectedAnnotation = nil
            pageRevision += 1
            refreshUndoState()
        }
        let temp = PDFUtilities.temporaryURL(named: title)
        guard doc.write(to: temp) else {
            showToast("Saving failed")
            return false
        }
        do {
            _ = try FileManager.default.replaceItemAt(fileURL, withItemAt: temp)
        } catch {
            showToast("Saving failed: \(error.localizedDescription)")
            return false
        }
        isDirty = false
        return true
    }

    func exportCopy() -> URL? {
        guard save() else { return nil }
        let url = PDFUtilities.temporaryURL(named: title)
        do {
            try FileManager.default.copyItem(at: fileURL, to: url)
            return url
        } catch {
            return nil
        }
    }

    func exportProtected(password: String) -> URL? {
        guard save(), let doc = document else { return nil }
        let url = PDFUtilities.temporaryURL(named: title + " (protected)")
        let options: [PDFDocumentWriteOption: Any] = [
            .userPasswordOption: password,
            .ownerPasswordOption: password
        ]
        return doc.write(to: url, withOptions: options) ? url : nil
    }

    func exportFlattened() -> URL? {
        guard save(), let data = document?.dataRepresentation(), let copy = PDFDocument(data: data) else { return nil }
        for index in 0..<copy.pageCount {
            PDFUtilities.replacePage(at: index, in: copy, rasterize: false, keep: { _ in false })
        }
        let url = PDFUtilities.temporaryURL(named: title + " (flattened)")
        return copy.write(to: url) ? url : nil
    }

    func exportImages() -> [URL] {
        guard save(), let doc = document else { return [] }
        var urls: [URL] = []
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        for index in 0..<doc.pageCount {
            guard let page = doc.page(at: index) else { continue }
            let bounds = page.bounds(for: .cropBox)
            let rotated = page.rotation % 180 != 0
            let size = rotated ? CGSize(width: bounds.height * 2, height: bounds.width * 2) : CGSize(width: bounds.width * 2, height: bounds.height * 2)
            let image = page.thumbnail(of: size, for: .cropBox)
            let url = folder.appendingPathComponent("\(DocumentLibrary.sanitize(title)) - page \(index + 1).png")
            if let data = image.pngData(), (try? data.write(to: url)) != nil {
                urls.append(url)
            }
        }
        return urls
    }

    func printDocument() {
        guard save(), let data = document?.dataRepresentation() else { return }
        let controller = UIPrintInteractionController.shared
        let info = UIPrintInfo(dictionary: nil)
        info.jobName = title
        info.outputType = .general
        controller.printInfo = info
        controller.printingItem = data
        _ = controller.present(animated: true, completionHandler: nil)
    }
}
