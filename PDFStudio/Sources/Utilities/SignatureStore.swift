import UIKit

struct SavedSignature: Identifiable {
    let url: URL
    let image: UIImage
    var id: URL { url }
}

/// Saved signatures live as PNG files in Application Support.
enum SignatureStore {
    static var folder: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        let folder = base.appendingPathComponent("Signatures", isDirectory: true)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return folder
    }

    static func load() -> [SavedSignature] {
        let urls = (try? FileManager.default.contentsOfDirectory(
            at: folder,
            includingPropertiesForKeys: [.creationDateKey]
        )) ?? []
        return urls
            .filter { $0.pathExtension.lowercased() == "png" }
            .sorted { $0.lastPathComponent < $1.lastPathComponent }
            .compactMap { url in
                guard let image = UIImage(contentsOfFile: url.path) else { return nil }
                return SavedSignature(url: url, image: image)
            }
    }

    @discardableResult
    static func save(_ image: UIImage) -> SavedSignature? {
        let name = String(format: "%.0f", Date().timeIntervalSince1970 * 1000) + ".png"
        let url = folder.appendingPathComponent(name)
        guard let data = image.pngData() else { return nil }
        do {
            try data.write(to: url, options: .atomic)
        } catch {
            return nil
        }
        return SavedSignature(url: url, image: image)
    }

    static func delete(_ signature: SavedSignature) {
        try? FileManager.default.removeItem(at: signature.url)
    }
}
