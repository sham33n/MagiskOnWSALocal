import PDFKit
import UIKit

/// A stamp that draws a bitmap (photos and signatures).
final class ImageStampAnnotation: PDFAnnotation {
    let image: UIImage

    init(image: UIImage, bounds: CGRect) {
        self.image = image
        super.init(bounds: bounds, forType: .stamp, withProperties: nil)
    }

    required init?(coder: NSCoder) {
        return nil
    }

    override func draw(with box: PDFDisplayBox, in context: CGContext) {
        guard let cgImage = image.cgImage else { return }
        context.saveGState()
        context.interpolationQuality = .high
        context.draw(cgImage, in: bounds)
        context.restoreGState()
    }
}

/// A black box that hides content. When the document is saved the page is rasterized,
/// so the text underneath is permanently removed.
final class RedactionAnnotation: PDFAnnotation {
    init(bounds: CGRect) {
        super.init(bounds: bounds, forType: .square, withProperties: nil)
        color = .black
        interiorColor = .black
    }

    required init?(coder: NSCoder) {
        super.init(coder: coder)
    }

    override func draw(with box: PDFDisplayBox, in context: CGContext) {
        context.saveGState()
        context.setFillColor(UIColor.black.cgColor)
        context.fill(bounds)
        context.restoreGState()
    }
}

extension PDFAnnotation {
    private var subtypeName: String {
        (type ?? "").replacingOccurrences(of: "/", with: "").lowercased()
    }

    /// Annotations the user may move, recolor or delete (not form fields or links).
    var isUserEditable: Bool {
        let name = subtypeName
        return name != "widget" && name != "link" && name != "popup"
    }

    var isTextBased: Bool {
        let name = subtypeName
        return name == "freetext" || name == "text"
    }

    var isFreeText: Bool { subtypeName == "freetext" }

    /// Annotations whose look scales with their bounds.
    var isResizable: Bool {
        if self is ImageStampAnnotation || self is RedactionAnnotation { return true }
        let name = subtypeName
        return name == "square" || name == "circle" || name == "freetext"
    }

    var displayName: String {
        if self is ImageStampAnnotation { return "Image" }
        if self is RedactionAnnotation { return "Redaction" }
        switch subtypeName {
        case "ink": return "Drawing"
        case "freetext": return "Text box"
        case "text": return "Note"
        case "square": return "Rectangle"
        case "circle": return "Ellipse"
        case "line": return "Line"
        case "highlight": return "Highlight"
        case "underline": return "Underline"
        case "strikeout": return "Strikethrough"
        default: return type ?? "Annotation"
        }
    }
}
