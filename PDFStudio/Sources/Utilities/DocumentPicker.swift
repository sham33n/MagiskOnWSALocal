import UIKit
import UniformTypeIdentifiers

/// Presents the system Files picker directly through UIKit.
///
/// SwiftUI's `.fileImporter` silently fails to appear when other sheets/covers are attached to the
/// same view, or when it's triggered from a `Menu`. Presenting from the top view controller avoids that.
/// Files are picked with `asCopy: true`, so iOS downloads iCloud/Drive files and hands us a local copy
/// we can always read (no security-scope issues).
final class DocumentPicker: NSObject, UIDocumentPickerDelegate {
    static let shared = DocumentPicker()

    private var handler: (([URL]) -> Void)?

    func present(types: [UTType] = [.pdf], allowsMultiple: Bool, onPick: @escaping ([URL]) -> Void) {
        // Let any menu or popover finish dismissing first, otherwise the presentation is dropped.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) {
            guard let presenter = Self.topViewController() else { return }
            let picker = UIDocumentPickerViewController(forOpeningContentTypes: types, asCopy: true)
            picker.allowsMultipleSelection = allowsMultiple
            picker.shouldShowFileExtensions = true
            picker.delegate = self
            self.handler = onPick
            presenter.present(picker, animated: true)
        }
    }

    func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) {
        let handler = handler
        self.handler = nil
        handler?(urls)
    }

    func documentPickerWasCancelled(_ controller: UIDocumentPickerViewController) {
        handler = nil
    }

    static func topViewController() -> UIViewController? {
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        let scene = scenes.first { $0.activationState == .foregroundActive } ?? scenes.first
        let window = scene?.windows.first { $0.isKeyWindow } ?? scene?.windows.first
        var top = window?.rootViewController
        while let presented = top?.presentedViewController, !presented.isBeingDismissed {
            top = presented
        }
        return top
    }

    /// Removes the temporary copies the picker created once they've been imported.
    static func cleanUp(_ urls: [URL]) {
        let temp = FileManager.default.temporaryDirectory.standardizedFileURL.resolvingSymlinksInPath().path
        for url in urls where url.standardizedFileURL.resolvingSymlinksInPath().path.hasPrefix(temp) {
            try? FileManager.default.removeItem(at: url)
        }
    }
}
