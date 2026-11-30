import PDFKit
import UIKit

enum PDFUtilities {
    static let a4 = CGSize(width: 595.276, height: 841.89)
    static let letter = CGSize(width: 612, height: 792)

    static func blankPage(size: CGSize) -> PDFPage {
        let renderer = UIGraphicsPDFRenderer(bounds: CGRect(origin: .zero, size: size))
        let data = renderer.pdfData { context in
            context.beginPage()
        }
        if let page = PDFDocument(data: data)?.page(at: 0) {
            return page
        }
        let page = PDFPage()
        page.setBounds(CGRect(origin: .zero, size: size), for: .mediaBox)
        return page
    }

    /// Re-renders a page into a fresh PDF page.
    ///
    /// - Parameters:
    ///   - rasterize: renders the page as an image (used for true redaction, so hidden text is gone).
    ///   - keep: annotations for which this returns true stay live (moved to the new page);
    ///     all others are drawn permanently into the page content.
    ///   - overlay: extra drawing in UIKit coordinates (origin top-left, size = page size).
    @discardableResult
    static func replacePage(
        at index: Int,
        in document: PDFDocument,
        rasterize: Bool,
        keep: (PDFAnnotation) -> Bool,
        overlay: ((CGContext, CGRect) -> Void)? = nil
    ) -> PDFPage? {
        guard let page = document.page(at: index) else { return nil }
        let box = page.bounds(for: .mediaBox)
        guard box.width > 0, box.height > 0 else { return nil }

        let originalRotation = page.rotation
        let annotations = page.annotations
        let kept = annotations.filter(keep)
        let baked = annotations.filter { !keep($0) }
        annotations.forEach { page.removeAnnotation($0) }
        page.rotation = 0

        let pageRect = CGRect(origin: .zero, size: box.size)
        let draw: (CGContext) -> Void = { ctx in
            ctx.saveGState()
            ctx.translateBy(x: 0, y: box.height)
            ctx.scaleBy(x: 1, y: -1)
            ctx.translateBy(x: -box.minX, y: -box.minY)
            page.draw(with: .mediaBox, to: ctx)
            for annotation in baked {
                ctx.saveGState()
                annotation.draw(with: .mediaBox, in: ctx)
                ctx.restoreGState()
            }
            ctx.restoreGState()
            if let overlay {
                ctx.saveGState()
                overlay(ctx, pageRect)
                ctx.restoreGState()
            }
        }

        var newPage: PDFPage?
        var holder: PDFDocument?
        if rasterize {
            let format = UIGraphicsImageRendererFormat()
            format.scale = 2.5
            format.opaque = true
            let image = UIGraphicsImageRenderer(size: box.size, format: format).image { context in
                UIColor.white.setFill()
                context.fill(pageRect)
                draw(context.cgContext)
            }
            newPage = PDFPage(image: image)
        } else {
            let data = UIGraphicsPDFRenderer(bounds: pageRect).pdfData { context in
                context.beginPage()
                draw(context.cgContext)
            }
            holder = PDFDocument(data: data)
            newPage = holder?.page(at: 0)
        }

        guard let replacement = newPage else {
            // Restore the original page state if rendering failed.
            page.rotation = originalRotation
            annotations.forEach { page.addAnnotation($0) }
            return nil
        }

        replacement.rotation = originalRotation
        document.removePage(at: index)
        document.insert(replacement, at: index)

        let offset = CGPoint(x: -box.minX, y: -box.minY)
        for annotation in kept {
            if offset != .zero {
                annotation.bounds = annotation.bounds.offsetBy(dx: offset.x, dy: offset.y)
            }
            replacement.addAnnotation(annotation)
        }
        _ = holder
        return replacement
    }

    /// Image stamps and redactions are custom-drawn, so they're burned into the page before writing.
    /// Returns true if any page changed.
    @discardableResult
    static func bakeSpecialAnnotations(in document: PDFDocument) -> Bool {
        var changed = false
        for index in 0..<document.pageCount {
            guard let page = document.page(at: index) else { continue }
            let annotations = page.annotations
            if annotations.contains(where: { $0 is RedactionAnnotation }) {
                replacePage(at: index, in: document, rasterize: true, keep: { _ in false })
                changed = true
            } else if annotations.contains(where: { $0 is ImageStampAnnotation }) {
                replacePage(at: index, in: document, rasterize: false, keep: { !($0 is ImageStampAnnotation) })
                changed = true
            }
        }
        return changed
    }

    static func temporaryURL(named name: String, ext: String = "pdf") -> URL {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return folder.appendingPathComponent(DocumentLibrary.sanitize(name)).appendingPathExtension(ext)
    }
}

extension UIImage {
    /// Applies orientation and caps the pixel size so images embed cleanly into PDFs.
    func normalized(maxDimension: CGFloat = 2400) -> UIImage {
        let pixelWidth = size.width * scale
        let pixelHeight = size.height * scale
        let ratio = min(1, maxDimension / max(pixelWidth, pixelHeight, 1))
        let target = CGSize(width: floor(pixelWidth * ratio), height: floor(pixelHeight * ratio))
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        return UIGraphicsImageRenderer(size: target, format: format).image { _ in
            draw(in: CGRect(origin: .zero, size: target))
        }
    }
}
