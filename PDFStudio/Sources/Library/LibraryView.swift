import PDFKit
import PhotosUI
import SwiftUI
import UniformTypeIdentifiers
import VisionKit

struct ShareItem: Identifiable {
    let id = UUID()
    let urls: [URL]
}

enum LibrarySort: String, CaseIterable, Identifiable {
    case date = "Date Modified"
    case name = "Name"
    case size = "Size"
    var id: String { rawValue }
}

struct LibraryView: View {
    @EnvironmentObject private var library: DocumentLibrary
    @AppStorage("ocrEnabled") private var ocrEnabled = true
    @AppStorage("librarySort") private var sort: LibrarySort = .date

    @State private var path: [PDFFileItem] = []
    @State private var searchText = ""
    @State private var showScanner = false
    @State private var showPhotoPicker = false
    @State private var photoItems: [PhotosPickerItem] = []
    @State private var showNewDocument = false
    @State private var selecting = false
    @State private var selection: [URL] = []
    @State private var renameTarget: PDFFileItem?
    @State private var renameText = ""
    @State private var deleteTarget: PDFFileItem?
    @State private var shareItem: ShareItem?
    @State private var busyMessage: String?

    private var filtered: [PDFFileItem] {
        let base = searchText.isEmpty
            ? library.files
            : library.files.filter { $0.name.localizedCaseInsensitiveContains(searchText) }
        switch sort {
        case .date: return base.sorted { $0.modified > $1.modified }
        case .name: return base.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        case .size: return base.sorted { $0.size > $1.size }
        }
    }

    var body: some View {
        NavigationStack(path: $path) {
            ScrollView {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 170, maximum: 240), spacing: 24)], spacing: 28) {
                    ForEach(filtered) { item in
                        cell(for: item)
                    }
                }
                .padding(24)
            }
            .overlay {
                if library.files.isEmpty {
                    emptyState
                }
            }
            .refreshable { library.refresh() }
            .searchable(text: $searchText, prompt: "Search PDFs")
            .navigationTitle(selecting ? "Select PDFs to Merge" : "PDF Studio")
            .navigationDestination(for: PDFFileItem.self) { item in
                EditorView(item: item)
            }
            .toolbar { toolbarContent }
        }
        .onOpenURL { url in
            let imported = library.importFiles([url])
            if let first = imported.first, let item = library.item(for: first) {
                path = [item]
            }
        }
        .onDrop(of: [.pdf], isTargeted: nil) { providers in
            handleDrop(providers)
        }
        .fullScreenCover(isPresented: $showScanner) {
            DocumentScannerView { images in
                showScanner = false
                buildPDF(from: images, name: "Scan " + Self.timestamp())
            } onCancel: {
                showScanner = false
            }
            .ignoresSafeArea()
        }
        .photosPicker(isPresented: $showPhotoPicker, selection: $photoItems, maxSelectionCount: 100, matching: .images)
        .onChange(of: photoItems) { items in
            guard !items.isEmpty else { return }
            convertPhotos(items)
        }
        .sheet(isPresented: $showNewDocument) {
            NewDocumentSheet { name, size, pages in
                if let url = library.createBlank(name: name, pageSize: size, pages: pages), let item = library.item(for: url) {
                    path.append(item)
                }
            }
        }
        .sheet(item: $shareItem) { item in
            ActivityView(items: item.urls)
        }
        .alert("Rename", isPresented: Binding(get: { renameTarget != nil }, set: { if !$0 { renameTarget = nil } })) {
            TextField("Name", text: $renameText)
            Button("Rename") {
                if let target = renameTarget { library.rename(target, to: renameText) }
                renameTarget = nil
            }
            Button("Cancel", role: .cancel) { renameTarget = nil }
        }
        .confirmationDialog(
            "Delete “\(deleteTarget?.name ?? "")”?",
            isPresented: Binding(get: { deleteTarget != nil }, set: { if !$0 { deleteTarget = nil } }),
            titleVisibility: .visible
        ) {
            Button("Delete", role: .destructive) {
                if let target = deleteTarget { library.delete(target) }
                deleteTarget = nil
            }
        } message: {
            Text("This can't be undone.")
        }
        .alert(
            library.errorMessage ?? "",
            isPresented: Binding(get: { library.errorMessage != nil }, set: { if !$0 { library.errorMessage = nil } })
        ) {
            Button("OK", role: .cancel) {}
        }
        .overlay {
            if let busyMessage {
                ZStack {
                    Color.black.opacity(0.25).ignoresSafeArea()
                    VStack(spacing: 14) {
                        ProgressView()
                        Text(busyMessage)
                    }
                    .padding(28)
                    .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 18))
                }
            }
        }
    }

    // MARK: Toolbar

    @ToolbarContentBuilder
    private var toolbarContent: some ToolbarContent {
        ToolbarItemGroup(placement: .navigationBarLeading) {
            if selecting {
                Button("Cancel") {
                    selecting = false
                    selection.removeAll()
                }
            } else {
                Menu {
                    Picker("Sort by", selection: $sort) {
                        ForEach(LibrarySort.allCases) { option in
                            Text(option.rawValue).tag(option)
                        }
                    }
                    Toggle(isOn: $ocrEnabled) {
                        Label("Recognize Text in Scans (OCR)", systemImage: "text.viewfinder")
                    }
                } label: {
                    Image(systemName: "line.3.horizontal.decrease.circle")
                }
            }
        }
        ToolbarItemGroup(placement: .navigationBarTrailing) {
            if selecting {
                Button("Merge \(selection.count)") { merge() }
                    .disabled(selection.count < 2)
                    .buttonStyle(.borderedProminent)
            } else {
                Button {
                    selecting = true
                } label: {
                    Label("Merge", systemImage: "arrow.triangle.merge")
                }
                .disabled(library.files.count < 2)
                Menu {
                    Button { importFromFiles() } label: { Label("Import PDF…", systemImage: "folder") }
                    Button { showScanner = true } label: { Label("Scan Document", systemImage: "doc.viewfinder") }
                        .disabled(!VNDocumentCameraViewController.isSupported)
                    Button { showPhotoPicker = true } label: { Label("Photos to PDF", systemImage: "photo.on.rectangle") }
                    Button { showNewDocument = true } label: { Label("New Blank PDF", systemImage: "doc.badge.plus") }
                } label: {
                    Image(systemName: "plus")
                }
            }
        }
    }

    // MARK: Cells

    private func cell(for item: PDFFileItem) -> some View {
        let order = selection.firstIndex(of: item.url)
        return Button {
            if selecting {
                if let order {
                    selection.remove(at: order)
                } else {
                    selection.append(item.url)
                }
            } else {
                path.append(item)
            }
        } label: {
            VStack(spacing: 8) {
                LibraryThumbnail(item: item)
                    .frame(height: 210)
                    .overlay(alignment: .topTrailing) {
                        if selecting {
                            ZStack {
                                Circle()
                                    .fill(order != nil ? Color.accentColor : Color.white.opacity(0.9))
                                    .frame(width: 28, height: 28)
                                    .overlay(Circle().stroke(Color.gray.opacity(0.5)))
                                if let order {
                                    Text("\(order + 1)").font(.caption.bold()).foregroundStyle(.white)
                                }
                            }
                            .padding(8)
                        }
                    }
                Text(item.name)
                    .font(.callout.weight(.medium))
                    .lineLimit(2)
                    .multilineTextAlignment(.center)
                Text("\(item.modified.formatted(date: .abbreviated, time: .shortened)) • \(item.sizeText)")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
        }
        .buttonStyle(.plain)
        .contextMenu {
            Button { path.append(item) } label: { Label("Open", systemImage: "doc.text") }
            Button {
                renameText = item.name
                renameTarget = item
            } label: { Label("Rename", systemImage: "pencil") }
            Button { library.duplicate(item) } label: { Label("Duplicate", systemImage: "plus.square.on.square") }
            Button { shareItem = ShareItem(urls: [item.url]) } label: { Label("Share", systemImage: "square.and.arrow.up") }
            Button(role: .destructive) { deleteTarget = item } label: { Label("Delete", systemImage: "trash") }
        }
    }

    private var emptyState: some View {
        VStack(spacing: 16) {
            Image(systemName: "doc.richtext")
                .font(.system(size: 64))
                .foregroundStyle(.secondary)
            Text("No PDFs yet").font(.title2.weight(.semibold))
            Text("Import a PDF from Files, scan a document, or turn photos into a PDF.")
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
            HStack {
                Button { importFromFiles() } label: { Label("Import PDF", systemImage: "folder") }
                    .buttonStyle(.borderedProminent)
                Button { showScanner = true } label: { Label("Scan", systemImage: "doc.viewfinder") }
                    .buttonStyle(.bordered)
                    .disabled(!VNDocumentCameraViewController.isSupported)
            }
        }
        .padding(40)
    }

    // MARK: Actions

    private static func timestamp() -> String {
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyy-MM-dd HH.mm"
        return formatter.string(from: Date())
    }

    private func importFromFiles() {
        DocumentPicker.shared.present(allowsMultiple: true) { urls in
            let imported = library.importFiles(urls)
            DocumentPicker.cleanUp(urls)
            if imported.count == 1, let item = library.item(for: imported[0]) {
                path.append(item)
            }
        }
    }

    /// Accepts PDFs dragged in from the Files app (Split View / Slide Over).
    private func handleDrop(_ providers: [NSItemProvider]) -> Bool {
        let pdfProviders = providers.filter { $0.hasItemConformingToTypeIdentifier(UTType.pdf.identifier) }
        guard !pdfProviders.isEmpty else { return false }
        for provider in pdfProviders {
            _ = provider.loadFileRepresentation(forTypeIdentifier: UTType.pdf.identifier) { url, _ in
                guard let url else { return }
                // The provided URL is only valid inside this callback, so copy it out first.
                let name = provider.suggestedName ?? url.deletingPathExtension().lastPathComponent
                let temp = PDFUtilities.temporaryURL(named: name)
                guard (try? FileManager.default.copyItem(at: url, to: temp)) != nil else { return }
                DispatchQueue.main.async {
                    library.importFiles([temp])
                    DocumentPicker.cleanUp([temp])
                }
            }
        }
        return true
    }

    private func merge() {
        let items = selection.compactMap { url in library.files.first { $0.url == url } }
        if let url = library.merge(items, name: "Merged " + Self.timestamp()), let item = library.item(for: url) {
            selecting = false
            selection.removeAll()
            path.append(item)
        }
    }

    private func convertPhotos(_ items: [PhotosPickerItem]) {
        busyMessage = "Loading photos…"
        Task {
            var images: [UIImage] = []
            for item in items {
                if let data = try? await item.loadTransferable(type: Data.self), let image = UIImage(data: data) {
                    images.append(image)
                }
            }
            await MainActor.run {
                photoItems = []
                busyMessage = nil
                if images.isEmpty {
                    library.errorMessage = "Couldn't load the selected photos."
                } else {
                    buildPDF(from: images, name: "Photos " + Self.timestamp())
                }
            }
        }
    }

    private func buildPDF(from images: [UIImage], name: String) {
        guard !images.isEmpty else { return }
        let recognize = ocrEnabled
        busyMessage = recognize ? "Creating PDF and recognizing text…" : "Creating PDF…"
        DispatchQueue.global(qos: .userInitiated).async {
            let data = ImagePDFBuilder.makePDF(from: images, recognizeText: recognize)
            DispatchQueue.main.async {
                busyMessage = nil
                if let url = library.save(data: data, named: name), let item = library.item(for: url) {
                    path.append(item)
                }
            }
        }
    }
}

struct LibraryThumbnail: View {
    @EnvironmentObject private var library: DocumentLibrary
    let item: PDFFileItem
    @State private var image: UIImage?

    var body: some View {
        ZStack {
            if let image {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFit()
                    .background(Color.white)
                    .shadow(color: .black.opacity(0.18), radius: 6, y: 3)
            } else {
                RoundedRectangle(cornerRadius: 6)
                    .fill(Color(.secondarySystemBackground))
                    .aspectRatio(0.72, contentMode: .fit)
                    .overlay(Image(systemName: "lock.doc").font(.largeTitle).foregroundStyle(.secondary))
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .task(id: item) {
            image = library.thumbnail(for: item, size: CGSize(width: 360, height: 420))
        }
    }
}

// MARK: - Scanner

struct DocumentScannerView: UIViewControllerRepresentable {
    var onFinish: ([UIImage]) -> Void
    var onCancel: () -> Void

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeUIViewController(context: Context) -> VNDocumentCameraViewController {
        let controller = VNDocumentCameraViewController()
        controller.delegate = context.coordinator
        return controller
    }

    func updateUIViewController(_ controller: VNDocumentCameraViewController, context: Context) {}

    final class Coordinator: NSObject, VNDocumentCameraViewControllerDelegate {
        let parent: DocumentScannerView

        init(_ parent: DocumentScannerView) {
            self.parent = parent
        }

        func documentCameraViewController(_ controller: VNDocumentCameraViewController, didFinishWith scan: VNDocumentCameraScan) {
            let images = (0..<scan.pageCount).map { scan.imageOfPage(at: $0) }
            parent.onFinish(images)
        }

        func documentCameraViewControllerDidCancel(_ controller: VNDocumentCameraViewController) {
            parent.onCancel()
        }

        func documentCameraViewController(_ controller: VNDocumentCameraViewController, didFailWithError error: Error) {
            parent.onCancel()
        }
    }
}

// MARK: - New document

struct NewDocumentSheet: View {
    var onCreate: (String, CGSize, Int) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var name = "Untitled"
    @State private var paper = 0
    @State private var landscape = false
    @State private var pages = 1

    private var size: CGSize {
        let base = paper == 0 ? PDFUtilities.a4 : PDFUtilities.letter
        return landscape ? CGSize(width: base.height, height: base.width) : base
    }

    var body: some View {
        NavigationStack {
            Form {
                TextField("Name", text: $name)
                Picker("Paper", selection: $paper) {
                    Text("A4").tag(0)
                    Text("US Letter").tag(1)
                }
                Toggle("Landscape", isOn: $landscape)
                Stepper("Pages: \(pages)", value: $pages, in: 1...200)
            }
            .navigationTitle("New PDF")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Create") {
                        onCreate(name, size, pages)
                        dismiss()
                    }
                }
            }
        }
        .presentationDetents([.medium])
    }
}
