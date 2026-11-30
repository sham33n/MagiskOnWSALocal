import UIKit
import Vision

/// Builds a PDF from images (scans or photos), optionally adding an invisible OCR text layer
/// so the result is searchable and selectable.
enum ImagePDFBuilder {
    static func makePDF(from images: [UIImage], recognizeText: Bool) -> Data {
        let renderer = UIGraphicsPDFRenderer(bounds: CGRect(origin: .zero, size: PDFUtilities.a4))
        return renderer.pdfData { context in
            for original in images {
                autoreleasepool {
                    let image = original.normalized(maxDimension: 2600)
                    let pageWidth: CGFloat = 612
                    let pageHeight = max(1, pageWidth * image.size.height / max(image.size.width, 1))
                    let pageRect = CGRect(x: 0, y: 0, width: pageWidth, height: pageHeight)
                    context.beginPage(withBounds: pageRect, pageInfo: [:])
                    image.draw(in: pageRect)

                    guard recognizeText, let cgImage = image.cgImage else { return }
                    let observations = recognize(cgImage)
                    let cg = context.cgContext
                    for observation in observations {
                        guard let candidate = observation.topCandidates(1).first else { continue }
                        let box = observation.boundingBox
                        let rect = CGRect(
                            x: box.minX * pageWidth,
                            y: (1 - box.maxY) * pageHeight,
                            width: box.width * pageWidth,
                            height: box.height * pageHeight
                        )
                        guard rect.width > 1, rect.height > 1 else { continue }
                        let font = UIFont.systemFont(ofSize: max(rect.height * 0.8, 1))
                        let string = candidate.string as NSString
                        let attributes: [NSAttributedString.Key: Any] = [
                            .font: font,
                            .foregroundColor: UIColor.clear
                        ]
                        let textWidth = string.size(withAttributes: attributes).width
                        cg.saveGState()
                        cg.translateBy(x: rect.minX, y: rect.minY)
                        if textWidth > 0 {
                            cg.scaleBy(x: rect.width / textWidth, y: 1)
                        }
                        string.draw(at: .zero, withAttributes: attributes)
                        cg.restoreGState()
                    }
                }
            }
        }
    }

    private static func recognize(_ image: CGImage) -> [VNRecognizedTextObservation] {
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.usesLanguageCorrection = true
        let handler = VNImageRequestHandler(cgImage: image, options: [:])
        do {
            try handler.perform([request])
        } catch {
            return []
        }
        return request.results ?? []
    }
}
