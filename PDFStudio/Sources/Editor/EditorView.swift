import PDFKit
import PhotosUI
import SwiftUI

enum EditorSheet: Identifiable {
    case pages, info, watermark, pageNumbers
    case share([URL])

    var id: String {
        switch self {
        case .pages: return "pages"
        case .info: return "info"
        case .watermark: return "watermark"
        case .pageNumbers: return "pageNumbers"
        case .share(let urls): return "share-" + urls.map(\.path).joined()
        }
    }
}

struct EditorView: View {
    @EnvironmentObject private var library: DocumentLibrary
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var scenePhase
    @StateObject private var model: EditorModel

    @State private var showSidebar = true
    @State private var showSearch = false
    @State private var sheet: EditorSheet?
    @State private var unlockPassword = ""
    @State private var showExportPassword = false
    @State private var exportPassword = ""
    @State private var showGoToPage = false
    @State private var goToPageText = ""
    @State private var photoItem: PhotosPickerItem?
    @State private var showPhotoPicker = false
    @State private var showSaveCopy = false
    @State private var saveCopyName = ""

    init(item: PDFFileItem) {
        _model = StateObject(wrappedValue: EditorModel(url: item.url))
    }

    var body: some View {
        VStack(spacing: 0) {
            ToolPalette(
                model: model,
                onPickImage: { showPhotoPicker = true },
                onPickSignature: { model.showSignaturePicker = true }
            )
            Divider()
            HStack(spacing: 0) {
                if showSidebar {
                    EditorSidebar(model: model)
                        .frame(width: 180)
                        .transition(.move(edge: .leading))
                    Divider()
                }
                documentArea
                if showSearch {
                    Divider()
                    SearchPanel(model: model)
                        .frame(width: 300)
                        .transition(.move(edge: .trailing))
                }
            }
        }
        .navigationTitle(model.title + (model.isDirty ? " •" : ""))
        .navigationBarTitleDisplayMode(.inline)
        .toolbar { toolbarContent }
        .sheet(item: $sheet) { sheet in
            sheetContent(sheet)
        }
        .photosPicker(isPresented: $showPhotoPicker, selection: $photoItem, matching: .images)
        .onChange(of: photoItem) { item in
            loadPhoto(item)
        }
        .alert("Password Required", isPresented: $model.needsPassword) {
            SecureField("Password", text: $unlockPassword)
            Button("Unlock") {
                if !model.unlock(with: unlockPassword) {
                    unlockPassword = ""
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { model.needsPassword = true }
                    model.showToast("Wrong password")
                }
            }
            Button("Cancel", role: .cancel) { dismiss() }
        } message: {
            Text("This PDF is protected. Enter its password to open it.")
        }
        .alert("Export with Password", isPresented: $showExportPassword) {
            SecureField("Password", text: $exportPassword)
            Button("Export") {
                let password = exportPassword
                exportPassword = ""
                guard !password.isEmpty else { return }
                if let url = model.exportProtected(password: password) { sheet = .share([url]) }
            }
            Button("Cancel", role: .cancel) { exportPassword = "" }
        } message: {
            Text("Anyone opening the exported copy will need this password.")
        }
        .alert("Go to Page", isPresented: $showGoToPage) {
            TextField("Page number", text: $goToPageText)
                .keyboardType(.numberPad)
            Button("Go") {
                if let number = Int(goToPageText), number >= 1, number <= model.pageCount {
                    model.goToPage(number - 1)
                }
                goToPageText = ""
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("1 – \(model.pageCount)")
        }
        .alert("Save a Copy", isPresented: $showSaveCopy) {
            TextField("Name", text: $saveCopyName)
            Button("Save") { saveCopy() }
            Button("Cancel", role: .cancel) {}
        }
        .onDisappear {
            if model.isDirty { model.save() }
        }
        .onChange(of: scenePhase) { phase in
            if phase != .active && model.isDirty { model.save() }
        }
    }

    // MARK: Document area

    private var documentArea: some View {
        ZStack(alignment: .bottom) {
            if model.document != nil {
                PDFKitView(model: model)
                    .ignoresSafeArea(edges: .bottom)
            } else if let error = model.loadError {
                VStack(spacing: 12) {
                    Image(systemName: "exclamationmark.triangle").font(.largeTitle)
                    Text(error)
                }
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                Color(.secondarySystemBackground)
            }

            VStack(spacing: 10) {
                contextBar
                if let toast = model.toast {
                    Text(toast)
                        .font(.callout.weight(.medium))
                        .padding(.horizontal, 16)
                        .padding(.vertical, 10)
                        .background(.regularMaterial, in: Capsule())
                        .transition(.opacity.combined(with: .move(edge: .bottom)))
                }
                if model.pageCount > 0 {
                    Button {
                        showGoToPage = true
                    } label: {
                        Text("\(model.currentPageIndex + 1) / \(model.pageCount)")
                            .font(.footnote.monospacedDigit())
                            .padding(.horizontal, 12)
                            .padding(.vertical, 6)
                            .background(.thinMaterial, in: Capsule())
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.bottom, 16)
            .animation(.easeInOut(duration: 0.2), value: model.toast)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .sheet(item: $model.textRequest) { request in
            TextEntrySheet(request: request, fontSize: model.fontSize) { text, size in
                model.completeTextRequest(request, text: text, fontSize: size)
            }
        }
        .sheet(isPresented: $model.showSignaturePicker) {
            SignatureSheet(model: model)
        }
    }

    @ViewBuilder
    private var contextBar: some View {
        if model.tool == .select && model.hasTextSelection {
            FloatingBar {
                Button { model.markupSelection(.highlight) } label: { Label("Highlight", systemImage: "highlighter") }
                Button { model.markupSelection(.underline) } label: { Label("Underline", systemImage: "underline") }
                Button { model.markupSelection(.strikeOut) } label: { Label("Strike", systemImage: "strikethrough") }
                Divider().frame(height: 20)
                Button { model.copySelection() } label: { Label("Copy", systemImage: "doc.on.doc") }
            }
        } else if model.tool == .move, let annotation = model.selectedAnnotation {
            FloatingBar {
                Text(annotation.displayName).font(.callout.weight(.semibold))
                Divider().frame(height: 20)
                if annotation.isTextBased {
                    Button { model.requestEditSelectedText() } label: { Label("Edit", systemImage: "pencil") }
                }
                if !(annotation is ImageStampAnnotation) && !(annotation is RedactionAnnotation) {
                    Button { model.recolorSelectedAnnotation() } label: {
                        Label("Apply Color", systemImage: "paintpalette")
                    }
                }
                if annotation.isResizable {
                    Button { model.scaleSelectedAnnotation(by: 0.85) } label: { Image(systemName: "minus.magnifyingglass") }
                    Button { model.scaleSelectedAnnotation(by: 1.18) } label: { Image(systemName: "plus.magnifyingglass") }
                }
                Button(role: .destructive) { model.deleteSelectedAnnotation() } label: {
                    Label("Delete", systemImage: "trash")
                }
            }
        } else if model.tool == .image && model.pendingImage != nil {
            FloatingBar { Text("Tap on the page where the image should go") }
        } else if model.tool == .signature && model.signatureImage != nil {
            FloatingBar {
                Text("Tap to place your signature")
                Button("Change") { model.showSignaturePicker = true }
            }
        } else if model.tool == .move && model.selectedAnnotation == nil {
            FloatingBar { Text("Tap an annotation to select it, drag to move it") }
        } else if model.tool == .redact {
            FloatingBar { Text("Drag over content to hide it permanently") }
        }
    }

    // MARK: Toolbar

    @ToolbarContentBuilder
    private var toolbarContent: some ToolbarContent {
        ToolbarItemGroup(placement: .navigationBarLeading) {
            Button {
                withAnimation { showSidebar.toggle() }
            } label: {
                Image(systemName: "sidebar.left")
            }
        }
        ToolbarItemGroup(placement: .navigationBarTrailing) {
            Button(action: model.undo) { Image(systemName: "arrow.uturn.backward") }
                .disabled(!model.canUndo)
                .keyboardShortcut("z", modifiers: .command)
            Button(action: model.redo) { Image(systemName: "arrow.uturn.forward") }
                .disabled(!model.canRedo)
                .keyboardShortcut("z", modifiers: [.command, .shift])
            Button {
                withAnimation { showSearch.toggle() }
            } label: {
                Image(systemName: "magnifyingglass")
            }
            .keyboardShortcut("f", modifiers: .command)
            Button {
                model.toggleBookmark()
            } label: {
                Image(systemName: model.bookmarks.contains(model.currentPageIndex) ? "bookmark.fill" : "bookmark")
            }
            Button { sheet = .pages } label: { Image(systemName: "square.grid.2x2") }
            Button {
                if model.save() { model.showToast("Saved") }
            } label: {
                Image(systemName: "square.and.arrow.down")
            }
            .keyboardShortcut("s", modifiers: .command)
            Button {
                if let url = model.exportCopy() { sheet = .share([url]) }
            } label: {
                Image(systemName: "square.and.arrow.up")
            }
            moreMenu
        }
    }

    private var moreMenu: some View {
        Menu {
            Section("Export") {
                Button { saveCopyName = model.title + " copy"; showSaveCopy = true } label: {
                    Label("Save a Copy…", systemImage: "plus.square.on.square")
                }
                Button { showExportPassword = true } label: {
                    Label("Export with Password…", systemImage: "lock")
                }
                Button {
                    if let url = model.exportFlattened() { sheet = .share([url]) }
                } label: {
                    Label("Export Flattened", systemImage: "square.3.layers.3d.down.right")
                }
                Button {
                    let urls = model.exportImages()
                    if !urls.isEmpty { sheet = .share(urls) }
                } label: {
                    Label("Export Pages as Images", systemImage: "photo.on.rectangle")
                }
                Button { model.printDocument() } label: { Label("Print", systemImage: "printer") }
                    .keyboardShortcut("p", modifiers: .command)
            }
            Section("Edit") {
                Button { sheet = .watermark } label: { Label("Add Watermark…", systemImage: "drop") }
                Button { sheet = .pageNumbers } label: { Label("Add Page Numbers…", systemImage: "number") }
                Button { model.rotateCurrentPage(by: 90) } label: { Label("Rotate Page Right", systemImage: "rotate.right") }
                Button { model.rotateCurrentPage(by: -90) } label: { Label("Rotate Page Left", systemImage: "rotate.left") }
                Button { model.insertBlankPage(after: model.currentPageIndex) } label: {
                    Label("Insert Blank Page", systemImage: "doc.badge.plus")
                }
                Button { sheet = .info } label: { Label("Document Info…", systemImage: "info.circle") }
            }
            Section("View") {
                Picker("Layout", selection: $model.displayMode) {
                    Text("Single Page").tag(PDFDisplayMode.singlePage)
                    Text("Continuous").tag(PDFDisplayMode.singlePageContinuous)
                    Text("Two Pages").tag(PDFDisplayMode.twoUp)
                    Text("Two Pages Continuous").tag(PDFDisplayMode.twoUpContinuous)
                }
                Toggle(isOn: Binding(
                    get: { model.displayDirection == .horizontal },
                    set: { model.displayDirection = $0 ? .horizontal : .vertical }
                )) {
                    Label("Scroll Horizontally", systemImage: "arrow.left.and.right")
                }
                Toggle(isOn: $model.displaysAsBook) {
                    Label("Book Layout (cover alone)", systemImage: "book")
                }
                Button { showGoToPage = true } label: { Label("Go to Page…", systemImage: "arrow.turn.down.right") }
            }
        } label: {
            Image(systemName: "ellipsis.circle")
        }
    }

    // MARK: Sheets

    @ViewBuilder
    private func sheetContent(_ sheet: EditorSheet) -> some View {
        switch sheet {
        case .pages:
            PageManagerView(model: model).environmentObject(library)
        case .info:
            DocumentInfoSheet(model: model)
        case .watermark:
            WatermarkSheet(model: model)
        case .pageNumbers:
            PageNumbersSheet(model: model)
        case .share(let urls):
            ActivityView(items: urls)
        }
    }

    // MARK: Actions

    private func loadPhoto(_ item: PhotosPickerItem?) {
        guard let item else { return }
        Task {
            if let data = try? await item.loadTransferable(type: Data.self), let image = UIImage(data: data) {
                await MainActor.run {
                    model.pendingImage = image.normalized(maxDimension: 2000)
                    model.tool = .image
                    photoItem = nil
                }
            } else {
                await MainActor.run {
                    model.showToast("Couldn't load that image")
                    photoItem = nil
                }
            }
        }
    }

    private func saveCopy() {
        guard model.save(), let data = model.document?.dataRepresentation() else { return }
        if library.save(data: data, named: saveCopyName) != nil {
            model.showToast("Saved “\(DocumentLibrary.sanitize(saveCopyName))” to your library")
        }
    }
}

/// A floating capsule toolbar shown above the page.
struct FloatingBar<Content: View>: View {
    @ViewBuilder var content: Content

    var body: some View {
        HStack(spacing: 14) {
            content
        }
        .labelStyle(.titleAndIcon)
        .font(.callout)
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .background(.regularMaterial, in: Capsule())
        .shadow(color: .black.opacity(0.12), radius: 8, y: 2)
    }
}
