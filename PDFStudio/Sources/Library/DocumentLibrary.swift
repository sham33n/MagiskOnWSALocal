import Foundation
import PDFKit
import UIKit

struct PDFFileItem: Identifiable, Hashable {
    let url: URL
    let modified: Date
    let size: Int64

    var id: URL { url }
    var name: String { url.deletingPathExtension().lastPathComponent }

    var sizeText: String {
        ByteCountFormatter.string(fromByteCount: size, countStyle: .file)
    }
}

/// Manages the PDFs stored in the app's Documents folder (also visible in the Files app).
final class DocumentLibrary: ObservableObject {
    @Published private(set) var files: [PDFFileItem] = []
    @Published var errorMessage: String?

    let folder: URL

    init() {
        folder = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        refresh()
    }

    func refresh() {
        let keys: [URLResourceKey] = [.contentModificationDateKey, .fileSizeKey]
        let urls = (try? FileManager.default.contentsOfDirectory(
            at: folder,
            includingPropertiesForKeys: keys,
            options: [.skipsHiddenFiles]
        )) ?? []
        files = urls
            .filter { $0.pathExtension.lowercased() == "pdf" }
            .map { url in
                let values = try? url.resourceValues(forKeys: Set(keys))
                return PDFFileItem(
                    url: url,
                    modified: values?.contentModificationDate ?? .distantPast,
                    size: Int64(values?.fileSize ?? 0)
                )
            }
            .sorted { $0.modified > $1.modified }
    }

    func item(for url: URL) -> PDFFileItem? {
        let target = url.standardizedFileURL.resolvingSymlinksInPath()
        return files.first { $0.url.standardizedFileURL.resolvingSymlinksInPath() == target }
    }

    func uniqueURL(for baseName: String) -> URL {
        let clean = Self.sanitize(baseName)
        var candidate = folder.appendingPathComponent(clean).appendingPathExtension("pdf")
        var counter = 2
        while FileManager.default.fileExists(atPath: candidate.path) {
            candidate = folder.appendingPathComponent("\(clean) \(counter)").appendingPathExtension("pdf")
            counter += 1
        }
        return candidate
    }

    static func sanitize(_ name: String) -> String {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: "/", with: "-")
            .replacingOccurrences(of: ":", with: "-")
        return trimmed.isEmpty ? "Untitled" : trimmed
    }

    /// Copies external files into the library. Returns the URLs of the copies.
    @discardableResult
    func importFiles(_ urls: [URL]) -> [URL] {
        var imported: [URL] = []
        let ownFolder = folder.standardizedFileURL.resolvingSymlinksInPath().path
        for url in urls {
            let accessing = url.startAccessingSecurityScopedResource()
            defer { if accessing { url.stopAccessingSecurityScopedResource() } }

            let parent = url.deletingLastPathComponent().standardizedFileURL.resolvingSymlinksInPath().path
            if parent == ownFolder {
                imported.append(url)
                continue
            }
            let destination = uniqueURL(for: url.deletingPathExtension().lastPathComponent)
            var coordinationError: NSError?
            var copyError: Error?
            NSFileCoordinator().coordinate(readingItemAt: url, options: [.withoutChanges], error: &coordinationError) { readURL in
                do {
                    try FileManager.default.copyItem(at: readURL, to: destination)
                } catch {
                    copyError = error
                }
            }
            if let error = copyError ?? coordinationError {
                errorMessage = "Couldn't import \(url.lastPathComponent): \(error.localizedDescription)"
            } else {
                imported.append(destination)
            }
        }
        refresh()
        return imported
    }

    func delete(_ item: PDFFileItem) {
        do {
            try FileManager.default.removeItem(at: item.url)
        } catch {
            errorMessage = error.localizedDescription
        }
        refresh()
    }

    func rename(_ item: PDFFileItem, to newName: String) {
        let clean = Self.sanitize(newName)
        guard clean != item.name else { return }
        do {
            try FileManager.default.moveItem(at: item.url, to: uniqueURL(for: clean))
        } catch {
            errorMessage = error.localizedDescription
        }
        refresh()
    }

    func duplicate(_ item: PDFFileItem) {
        do {
            try FileManager.default.copyItem(at: item.url, to: uniqueURL(for: item.name + " copy"))
        } catch {
            errorMessage = error.localizedDescription
        }
        refresh()
    }

    @discardableResult
    func save(_ document: PDFDocument, named name: String) -> URL? {
        let destination = uniqueURL(for: name)
        guard document.write(to: destination) else {
            errorMessage = "Couldn't save \(name)."
            return nil
        }
        refresh()
        return destination
    }

    @discardableResult
    func save(data: Data, named name: String) -> URL? {
        let destination = uniqueURL(for: name)
        do {
            try data.write(to: destination, options: .atomic)
        } catch {
            errorMessage = error.localizedDescription
            return nil
        }
        refresh()
        return destination
    }

    func createBlank(name: String, pageSize: CGSize, pages: Int) -> URL? {
        let document = PDFDocument()
        for index in 0..<max(1, pages) {
            document.insert(PDFUtilities.blankPage(size: pageSize), at: index)
        }
        return save(document, named: name)
    }

    func merge(_ items: [PDFFileItem], name: String) -> URL? {
        let output = PDFDocument()
        for item in items {
            guard let data = try? Data(contentsOf: item.url), let document = PDFDocument(data: data) else { continue }
            if document.isLocked {
                errorMessage = "\(item.name) is password-protected and was skipped."
                continue
            }
            for index in 0..<document.pageCount {
                if let page = document.page(at: index)?.copy() as? PDFPage {
                    output.insert(page, at: output.pageCount)
                }
            }
        }
        guard output.pageCount > 0 else {
            errorMessage = "Nothing to merge."
            return nil
        }
        return save(output, named: name)
    }

    func thumbnail(for item: PDFFileItem, size: CGSize) -> UIImage? {
        guard let document = PDFDocument(url: item.url) else { return nil }
        if document.isLocked { return nil }
        return document.page(at: 0)?.thumbnail(of: size, for: .cropBox)
    }
}
