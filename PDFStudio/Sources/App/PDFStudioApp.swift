import SwiftUI

@main
struct PDFStudioApp: App {
    @StateObject private var library = DocumentLibrary()

    var body: some Scene {
        WindowGroup {
            LibraryView()
                .environmentObject(library)
        }
    }
}
