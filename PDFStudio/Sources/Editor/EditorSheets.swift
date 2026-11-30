import PDFKit
import PencilKit
import SwiftUI
import UniformTypeIdentifiers

// MARK: - Share sheet

struct ActivityView: UIViewControllerRepresentable {
    let items: [Any]

    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: items, applicationActivities: nil)
    }

    func updateUIViewController(_ controller: UIActivityViewController, context: Context) {}
}

// MARK: - Text entry

struct TextEntrySheet: View {
    let request: TextRequest
    let onCommit: (String, CGFloat) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var text: String
    @State private var fontSize: CGFloat
    @FocusState private var focused: Bool

    init(request: TextRequest, fontSize: CGFloat, onCommit: @escaping (String, CGFloat) -> Void) {
        self.request = request
        self.onCommit = onCommit
        _text = State(initialValue: request.initialText)
        _fontSize = State(initialValue: fontSize)
    }

    private var isNote: Bool {
        if case .note = request.kind { return true }
        if case let .edit(annotation) = request.kind { return !annotation.isFreeText }
        return false
    }

    private var isEdit: Bool {
        if case .edit = request.kind { return true }
        return false
    }

    var body: some View {
        NavigationStack {
            Form {
                Section(isNote ? "Note" : "Text") {
                    TextEditor(text: $text)
                        .frame(minHeight: 160)
                        .focused($focused)
                }
                if !isNote && !isEdit {
                    Section("Font size: \(Int(fontSize)) pt") {
                        Slider(value: $fontSize, in: 8...72, step: 1)
                        Text("Preview")
                            .font(.system(size: min(fontSize, 48)))
                    }
                }
            }
            .navigationTitle(isEdit ? "Edit Text" : (isNote ? "Add Note" : "Add Text"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(isEdit ? "Save" : "Add") {
                        onCommit(text, fontSize)
                        dismiss()
                    }
                    .disabled(text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
            .onAppear { focused = true }
        }
        .presentationDetents([.medium, .large])
    }
}

// MARK: - Signatures

struct SignatureCanvas: UIViewRepresentable {
    @Binding var drawing: PKDrawing

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeUIView(context: Context) -> PKCanvasView {
        let canvas = PKCanvasView()
        canvas.drawingPolicy = .anyInput
        canvas.tool = PKInkingTool(.pen, color: .black, width: 4)
        canvas.backgroundColor = .white
        canvas.isOpaque = true
        canvas.overrideUserInterfaceStyle = .light
        canvas.isScrollEnabled = false
        canvas.delegate = context.coordinator
        return canvas
    }

    func updateUIView(_ canvas: PKCanvasView, context: Context) {
        context.coordinator.parent = self
        if canvas.drawing != drawing {
            canvas.drawing = drawing
        }
    }

    final class Coordinator: NSObject, PKCanvasViewDelegate {
        var parent: SignatureCanvas

        init(_ parent: SignatureCanvas) {
            self.parent = parent
        }

        func canvasViewDrawingDidChange(_ canvasView: PKCanvasView) {
            let drawing = canvasView.drawing
            DispatchQueue.main.async { self.parent.drawing = drawing }
        }
    }
}

struct SignatureSheet: View {
    @ObservedObject var model: EditorModel
    @Environment(\.dismiss) private var dismiss
    @State private var signatures: [SavedSignature] = SignatureStore.load()
    @State private var drawing = PKDrawing()
    @State private var creating = false

    var body: some View {
        NavigationStack {
            Group {
                if creating || signatures.isEmpty {
                    signaturePad
                } else {
                    signatureList
                }
            }
            .navigationTitle(creating || signatures.isEmpty ? "New Signature" : "Signatures")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
            }
        }
    }

    private var signaturePad: some View {
        VStack(spacing: 16) {
            Text("Sign with your finger or Apple Pencil")
                .foregroundStyle(.secondary)
            ZStack(alignment: .bottom) {
                SignatureCanvas(drawing: $drawing)
                Rectangle()
                    .fill(Color.gray.opacity(0.4))
                    .frame(height: 1)
                    .padding(.horizontal, 30)
                    .padding(.bottom, 60)
                    .allowsHitTesting(false)
            }
            .frame(height: 280)
            .clipShape(RoundedRectangle(cornerRadius: 14))
            .overlay(RoundedRectangle(cornerRadius: 14).stroke(Color.gray.opacity(0.3)))

            HStack {
                Button("Clear") { drawing = PKDrawing() }
                if !signatures.isEmpty {
                    Button("Back") { creating = false }
                }
                Spacer()
                Button("Save & Use") { saveAndUse() }
                    .buttonStyle(.borderedProminent)
                    .disabled(drawing.strokes.isEmpty)
            }
            Spacer()
        }
        .padding(24)
    }

    private var signatureList: some View {
        ScrollView {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 220), spacing: 16)], spacing: 16) {
                ForEach(signatures) { signature in
                    Button {
                        use(signature.image)
                    } label: {
                        Image(uiImage: signature.image)
                            .resizable()
                            .scaledToFit()
                            .frame(height: 90)
                            .frame(maxWidth: .infinity)
                            .padding()
                            .background(Color.white, in: RoundedRectangle(cornerRadius: 12))
                            .overlay(RoundedRectangle(cornerRadius: 12).stroke(Color.gray.opacity(0.3)))
                    }
                    .buttonStyle(.plain)
                    .contextMenu {
                        Button(role: .destructive) {
                            SignatureStore.delete(signature)
                            signatures = SignatureStore.load()
                        } label: {
                            Label("Delete Signature", systemImage: "trash")
                        }
                    }
                }
            }
            .padding(20)

            Button {
                drawing = PKDrawing()
                creating = true
            } label: {
                Label("New Signature", systemImage: "plus")
            }
            .buttonStyle(.bordered)

            Text("Tip: touch and hold a signature to delete it.")
                .font(.footnote)
                .foregroundStyle(.secondary)
                .padding(.top, 8)
        }
    }

    private func saveAndUse() {
        var image: UIImage?
        let bounds = drawing.bounds.insetBy(dx: -12, dy: -12)
        UITraitCollection(userInterfaceStyle: .light).performAsCurrent {
            image = drawing.image(from: bounds, scale: 3)
        }
        guard let image else { return }
        SignatureStore.save(image)
        use(image)
    }

    private func use(_ image: UIImage) {
        model.signatureImage = image
        model.tool = .signature
        model.showToast("Tap on the page to place your signature")
        dismiss()
    }
}

// MARK: - Page manager

struct PageManagerView: View {
    @ObservedObject var model: EditorModel
    @EnvironmentObject private var library: DocumentLibrary
    @Environment(\.dismiss) private var dismiss
    @State private var selection = Set<ObjectIdentifier>()
    @State private var editMode: EditMode = .active
    @State private var message: String?

    var body: some View {
        NavigationStack {
            List(selection: $selection) {
                ForEach(model.pageItems) { item in
                    HStack(spacing: 16) {
                        PageThumbnail(page: item.page, maxSide: 80, revision: model.pageRevision + model.annotationRevision)
                            .frame(width: 80, height: 80)
                        VStack(alignment: .leading, spacing: 4) {
                            Text("Page \(item.index + 1)").font(.headline)
                            Text(sizeDescription(item.page))
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                    .padding(.vertical, 4)
                    .tag(item.id)
                }
                .onMove { source, destination in
                    model.movePages(fromOffsets: source, toOffset: destination)
                }
            }
            .environment(\.editMode, $editMode)
            .navigationTitle(selection.isEmpty ? "\(model.pageCount) Pages" : "\(selection.count) Selected")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(selection.count == model.pageCount ? "Select None" : "Select All") {
                        if selection.count == model.pageCount {
                            selection.removeAll()
                        } else {
                            selection = Set(model.pageItems.map(\.id))
                        }
                    }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
                ToolbarItemGroup(placement: .bottomBar) {
                    Button { model.rotatePages(selection, by: -90) } label: { Label("Rotate Left", systemImage: "rotate.left") }
                        .disabled(selection.isEmpty)
                    Button { model.rotatePages(selection, by: 90) } label: { Label("Rotate Right", systemImage: "rotate.right") }
                        .disabled(selection.isEmpty)
                    Button { model.duplicatePages(selection) } label: { Label("Duplicate", systemImage: "plus.square.on.square") }
                        .disabled(selection.isEmpty)
                    Button { extract() } label: { Label("Extract", systemImage: "doc.on.doc") }
                        .disabled(selection.isEmpty)
                    Spacer()
                    Menu {
                        Button { model.insertBlankPage(after: insertionIndex) } label: {
                            Label("Blank Page", systemImage: "doc")
                        }
                        Button { insertFromFiles() } label: {
                            Label("Pages from Another PDF…", systemImage: "doc.badge.plus")
                        }
                    } label: {
                        Label("Insert", systemImage: "plus")
                    }
                    Spacer()
                    Button(role: .destructive) {
                        model.deletePages(selection)
                        selection.removeAll()
                    } label: {
                        Label("Delete", systemImage: "trash")
                    }
                    .disabled(selection.isEmpty)
                }
            }
            .alert(message ?? "", isPresented: Binding(get: { message != nil }, set: { if !$0 { message = nil } })) {
                Button("OK", role: .cancel) {}
            }
        }
    }

    private func insertFromFiles() {
        let index = insertionIndex
        DocumentPicker.shared.present(allowsMultiple: false) { urls in
            guard let url = urls.first else { return }
            model.insertPages(from: url, after: index)
            DocumentPicker.cleanUp(urls)
        }
    }

    /// New pages go after the last selected page, or at the end.
    private var insertionIndex: Int {
        let selectedIndexes = model.pageItems.filter { selection.contains($0.id) }.map(\.index)
        return selectedIndexes.max() ?? (model.pageCount - 1)
    }

    private func sizeDescription(_ page: PDFPage) -> String {
        let bounds = page.bounds(for: .cropBox)
        let mm = { (points: CGFloat) in Int((points / 72 * 25.4).rounded()) }
        var text = "\(mm(bounds.width)) × \(mm(bounds.height)) mm"
        if page.rotation != 0 { text += " • rotated \(page.rotation)°" }
        if !page.annotations.isEmpty { text += " • \(page.annotations.count) annotation(s)" }
        return text
    }

    private func extract() {
        guard model.save(), let output = model.extractPages(selection) else { return }
        let name = "\(model.title) – pages"
        if library.save(output, named: name) != nil {
            message = "Saved \(output.pageCount) page(s) as a new PDF in your library."
        }
    }
}

// MARK: - Watermark

struct WatermarkSheet: View {
    @ObservedObject var model: EditorModel
    @Environment(\.dismiss) private var dismiss
    @State private var text = "CONFIDENTIAL"
    @State private var color: Color = .red
    @State private var opacity = 0.2
    @State private var size: CGFloat = 64

    var body: some View {
        NavigationStack {
            Form {
                Section("Text") {
                    TextField("Watermark text", text: $text)
                }
                Section("Style") {
                    ColorPicker("Color", selection: $color, supportsOpacity: false)
                    VStack(alignment: .leading) {
                        Text("Opacity \(Int(opacity * 100))%")
                        Slider(value: $opacity, in: 0.05...1)
                    }
                    VStack(alignment: .leading) {
                        Text("Size \(Int(size)) pt")
                        Slider(value: $size, in: 18...160, step: 1)
                    }
                }
                Section {
                    Text("The watermark is drawn diagonally across every page. This can't be undone, but your annotations stay editable.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            }
            .navigationTitle("Watermark")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Apply") {
                        model.applyWatermark(text: text, color: UIColor(color), opacity: opacity, size: size)
                        dismiss()
                    }
                    .disabled(text.isEmpty)
                }
            }
        }
    }
}

// MARK: - Page numbers

struct PageNumbersSheet: View {
    @ObservedObject var model: EditorModel
    @Environment(\.dismiss) private var dismiss
    @State private var format = "Page {n} of {total}"
    @State private var position = 1
    @State private var size: CGFloat = 10

    private let formats = ["{n}", "Page {n}", "Page {n} of {total}", "{n} / {total}", "- {n} -"]

    var body: some View {
        NavigationStack {
            Form {
                Section("Format") {
                    Picker("Format", selection: $format) {
                        ForEach(formats, id: \.self) { item in
                            Text(item.replacingOccurrences(of: "{n}", with: "3").replacingOccurrences(of: "{total}", with: "12"))
                                .tag(item)
                        }
                    }
                    .pickerStyle(.inline)
                    .labelsHidden()
                }
                Section("Position (bottom of page)") {
                    Picker("Position", selection: $position) {
                        Text("Left").tag(0)
                        Text("Center").tag(1)
                        Text("Right").tag(2)
                    }
                    .pickerStyle(.segmented)
                    VStack(alignment: .leading) {
                        Text("Size \(Int(size)) pt")
                        Slider(value: $size, in: 6...24, step: 1)
                    }
                }
            }
            .navigationTitle("Page Numbers")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Apply") {
                        model.applyPageNumbers(format: format, position: position, size: size)
                        dismiss()
                    }
                }
            }
        }
    }
}

// MARK: - Document info

struct DocumentInfoSheet: View {
    @ObservedObject var model: EditorModel
    @Environment(\.dismiss) private var dismiss
    @State private var title = ""
    @State private var author = ""
    @State private var subject = ""
    @State private var keywords = ""

    var body: some View {
        NavigationStack {
            Form {
                Section("Properties") {
                    TextField("Title", text: $title)
                    TextField("Author", text: $author)
                    TextField("Subject", text: $subject)
                    TextField("Keywords (comma separated)", text: $keywords)
                }
                Section("Details") {
                    row("File", model.fileURL.lastPathComponent)
                    row("Pages", "\(model.pageCount)")
                    if let doc = model.document {
                        row("PDF version", "\(doc.majorVersion).\(doc.minorVersion)")
                        row("Encrypted", doc.isEncrypted ? "Yes" : "No")
                        row("Annotations", "\(annotationCount(doc))")
                    }
                    if let size = try? model.fileURL.resourceValues(forKeys: [.fileSizeKey]).fileSize {
                        row("File size", ByteCountFormatter.string(fromByteCount: Int64(size), countStyle: .file))
                    }
                }
            }
            .navigationTitle("Document Info")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        model.setMetadata(title: title, author: author, subject: subject, keywords: keywords)
                        dismiss()
                    }
                }
            }
            .onAppear {
                let info = model.metadata()
                title = info["title"] ?? ""
                author = info["author"] ?? ""
                subject = info["subject"] ?? ""
                keywords = info["keywords"] ?? ""
            }
        }
    }

    private func row(_ label: String, _ value: String) -> some View {
        HStack {
            Text(label)
            Spacer()
            Text(value).foregroundStyle(.secondary)
        }
    }

    private func annotationCount(_ doc: PDFDocument) -> Int {
        (0..<doc.pageCount).reduce(0) { total, index in
            total + (doc.page(at: index)?.annotations.filter(\.isUserEditable).count ?? 0)
        }
    }
}
