import PDFKit
import SwiftUI

// MARK: - Tool palette

struct ToolPalette: View {
    @ObservedObject var model: EditorModel
    var onPickImage: () -> Void
    var onPickSignature: () -> Void

    private let swatches: [Color] = [.black, .red, .orange, .yellow, .green, .blue, .purple]
    private let groups: [[EditorTool]] = [
        [.select, .move],
        [.pen, .highlighter, .eraser],
        [.text, .note],
        [.rectangle, .ellipse, .line, .arrow],
        [.signature, .image, .redact]
    ]

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                ForEach(groups.indices, id: \.self) { groupIndex in
                    HStack(spacing: 2) {
                        ForEach(groups[groupIndex]) { tool in
                            toolButton(tool)
                        }
                    }
                    if groupIndex < groups.count - 1 {
                        Divider().frame(height: 26).padding(.horizontal, 4)
                    }
                }

                Divider().frame(height: 26).padding(.horizontal, 4)

                ForEach(swatches, id: \.self) { swatch in
                    Button {
                        model.color = swatch
                    } label: {
                        Circle()
                            .fill(swatch)
                            .frame(width: 22, height: 22)
                            .overlay(Circle().stroke(Color.primary.opacity(0.25), lineWidth: 1))
                            .padding(3)
                            .overlay(
                                Circle().stroke(Color.accentColor, lineWidth: UIColor(model.color) == UIColor(swatch) ? 2 : 0)
                            )
                    }
                    .buttonStyle(.plain)
                }
                ColorPicker("Color", selection: $model.color, supportsOpacity: false)
                    .labelsHidden()
                    .frame(width: 32)

                Divider().frame(height: 26).padding(.horizontal, 4)

                Menu {
                    Section("Line width") {
                        ForEach([1, 2, 3, 5, 8, 12], id: \.self) { width in
                            Button {
                                model.lineWidth = CGFloat(width)
                            } label: {
                                if Int(model.lineWidth) == width {
                                    Label("\(width) pt", systemImage: "checkmark")
                                } else {
                                    Text("\(width) pt")
                                }
                            }
                        }
                    }
                    Section("Opacity") {
                        ForEach([100, 75, 50, 25], id: \.self) { value in
                            Button {
                                model.opacity = Double(value) / 100
                            } label: {
                                if Int((model.opacity * 100).rounded()) == value {
                                    Label("\(value)%", systemImage: "checkmark")
                                } else {
                                    Text("\(value)%")
                                }
                            }
                        }
                    }
                    Toggle(isOn: $model.fillShapes) {
                        Label("Fill Shapes", systemImage: "square.fill")
                    }
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "lineweight")
                        Text("\(Int(model.lineWidth))")
                            .font(.caption.monospacedDigit())
                    }
                    .frame(height: 36)
                    .padding(.horizontal, 8)
                }

                Toggle(isOn: $model.pencilOnly) {
                    Image(systemName: "applepencil")
                }
                .toggleStyle(.button)
                .help("Draw with Apple Pencil only; fingers scroll")
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 6)
        }
        .background(Color(.systemBackground))
    }

    private func toolButton(_ tool: EditorTool) -> some View {
        let selected = model.tool == tool
        return Button {
            switch tool {
            case .signature:
                onPickSignature()
            case .image:
                onPickImage()
            default:
                model.tool = tool
            }
        } label: {
            Image(systemName: tool.symbol)
                .font(.system(size: 17, weight: .medium))
                .frame(width: 38, height: 36)
                .foregroundStyle(selected ? Color.accentColor : Color.primary)
                .background(
                    RoundedRectangle(cornerRadius: 8)
                        .fill(selected ? Color.accentColor.opacity(0.16) : Color.clear)
                )
        }
        .buttonStyle(.plain)
        .accessibilityLabel(tool.title)
        .help(tool.title)
    }
}

// MARK: - Page thumbnail

struct PageThumbnail: View {
    let page: PDFPage
    let maxSide: CGFloat
    let revision: Int

    @State private var image: UIImage?

    private var aspect: CGFloat {
        let bounds = page.bounds(for: .cropBox)
        let rotated = page.rotation % 180 != 0
        let width = rotated ? bounds.height : bounds.width
        let height = rotated ? bounds.width : bounds.height
        return height > 0 ? width / height : 0.7
    }

    var body: some View {
        ZStack {
            Color.white
            if let image {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFit()
            }
        }
        .aspectRatio(aspect, contentMode: .fit)
        .frame(maxWidth: maxSide, maxHeight: maxSide)
        .shadow(color: .black.opacity(0.15), radius: 2, y: 1)
        .task(id: "\(ObjectIdentifier(page).hashValue)-\(revision)-\(page.rotation)") {
            image = page.thumbnail(of: CGSize(width: maxSide * 2, height: maxSide * 2), for: .cropBox)
        }
    }
}

// MARK: - Sidebar

struct OutlineEntry: Identifiable {
    let id = UUID()
    let outline: PDFOutline
    let depth: Int
}

struct EditorSidebar: View {
    @ObservedObject var model: EditorModel
    @State private var mode = 0
    @State private var outline: [OutlineEntry] = []

    var body: some View {
        VStack(spacing: 0) {
            Picker("Sidebar", selection: $mode) {
                Image(systemName: "doc.on.doc").tag(0)
                Image(systemName: "list.bullet.indent").tag(1)
                Image(systemName: "bookmark").tag(2)
            }
            .pickerStyle(.segmented)
            .padding(8)

            switch mode {
            case 0:
                thumbnails
            case 1:
                outlineList
            default:
                bookmarkList
            }
        }
        .background(Color(.secondarySystemBackground))
        .onAppear(perform: loadOutline)
        .onChange(of: model.pageRevision) { _ in loadOutline() }
    }

    private var thumbnails: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(spacing: 14) {
                    ForEach(model.pageItems) { item in
                        let current = item.index == model.currentPageIndex
                        Button {
                            model.goToPage(item.index)
                        } label: {
                            VStack(spacing: 4) {
                                PageThumbnail(
                                    page: item.page,
                                    maxSide: 120,
                                    revision: model.pageRevision + model.annotationRevision
                                )
                                .overlay(
                                    RoundedRectangle(cornerRadius: 2)
                                        .stroke(current ? Color.accentColor : Color.clear, lineWidth: 3)
                                )
                                HStack(spacing: 3) {
                                    if model.bookmarks.contains(item.index) {
                                        Image(systemName: "bookmark.fill").foregroundStyle(.red)
                                    }
                                    Text("\(item.index + 1)")
                                }
                                .font(.caption2.weight(current ? .bold : .regular))
                            }
                        }
                        .buttonStyle(.plain)
                        .id(item.index)
                        .contextMenu {
                            Button { model.rotatePages([item.id], by: 90) } label: { Label("Rotate Right", systemImage: "rotate.right") }
                            Button { model.rotatePages([item.id], by: -90) } label: { Label("Rotate Left", systemImage: "rotate.left") }
                            Button { model.duplicatePages([item.id]) } label: { Label("Duplicate", systemImage: "plus.square.on.square") }
                            Button { model.insertBlankPage(after: item.index) } label: { Label("Insert Blank Page After", systemImage: "doc.badge.plus") }
                            Button(role: .destructive) { model.deletePages([item.id]) } label: { Label("Delete", systemImage: "trash") }
                        }
                    }
                }
                .padding(.vertical, 10)
            }
            .onChange(of: model.currentPageIndex) { index in
                withAnimation { proxy.scrollTo(index, anchor: .center) }
            }
        }
    }

    private var outlineList: some View {
        Group {
            if outline.isEmpty {
                placeholder("This PDF has no table of contents")
            } else {
                List(outline) { entry in
                    Button {
                        if let destination = entry.outline.destination {
                            model.pdfView?.go(to: destination)
                        }
                    } label: {
                        Text(entry.outline.label ?? "Untitled")
                            .font(entry.depth == 0 ? .callout.weight(.semibold) : .callout)
                            .padding(.leading, CGFloat(entry.depth) * 12)
                    }
                }
                .listStyle(.plain)
            }
        }
    }

    private var bookmarkList: some View {
        Group {
            if model.bookmarks.isEmpty {
                placeholder("Tap the bookmark button in the toolbar to bookmark a page")
            } else {
                List(model.bookmarks, id: \.self) { index in
                    Button {
                        model.goToPage(index)
                    } label: {
                        Label("Page \(index + 1)", systemImage: "bookmark.fill")
                    }
                }
                .listStyle(.plain)
            }
        }
    }

    private func placeholder(_ text: String) -> some View {
        Text(text)
            .font(.footnote)
            .foregroundStyle(.secondary)
            .multilineTextAlignment(.center)
            .padding()
            .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func loadOutline() {
        var entries: [OutlineEntry] = []
        func walk(_ node: PDFOutline, depth: Int) {
            for index in 0..<node.numberOfChildren {
                guard let child = node.child(at: index) else { continue }
                entries.append(OutlineEntry(outline: child, depth: depth))
                walk(child, depth: depth + 1)
            }
        }
        if let root = model.document?.outlineRoot {
            walk(root, depth: 0)
        }
        outline = entries
    }
}

// MARK: - Search

struct SearchPanel: View {
    struct Result: Identifiable {
        let id = UUID()
        let selection: PDFSelection
        let pageIndex: Int
        let context: String
    }

    @ObservedObject var model: EditorModel
    @State private var query = ""
    @State private var matchCase = false
    @State private var results: [Result] = []
    @State private var searched = false
    @FocusState private var focused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                TextField("Search document", text: $query)
                    .focused($focused)
                    .submitLabel(.search)
                    .onSubmit(runSearch)
                    .autocorrectionDisabled()
                if !query.isEmpty {
                    Button {
                        query = ""
                        clear()
                    } label: {
                        Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary)
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(10)
            .background(Color(.tertiarySystemFill), in: RoundedRectangle(cornerRadius: 10))

            Toggle("Match case", isOn: $matchCase)
                .font(.footnote)
                .onChange(of: matchCase) { _ in if searched { runSearch() } }

            if searched {
                Text(results.count == 1 ? "1 result" : "\(results.count) results")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }

            List(results) { result in
                Button {
                    model.pdfView?.go(to: result.selection)
                    model.pdfView?.setCurrentSelection(result.selection, animate: true)
                } label: {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Page \(result.pageIndex + 1)")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        Text(result.context)
                            .font(.callout)
                            .lineLimit(3)
                    }
                }
            }
            .listStyle(.plain)
        }
        .padding(12)
        .background(Color(.systemBackground))
        .onAppear { focused = true }
        .onDisappear { model.pdfView?.highlightedSelections = nil }
    }

    private func clear() {
        results = []
        searched = false
        model.pdfView?.highlightedSelections = nil
    }

    private func runSearch() {
        let term = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let doc = model.document, !term.isEmpty else {
            clear()
            return
        }
        let found = doc.findString(term, withOptions: matchCase ? [] : [.caseInsensitive])
        results = found.prefix(1000).map { selection in
            let context = (selection.copy() as? PDFSelection) ?? selection
            context.extend(atStart: 30)
            context.extend(atEnd: 50)
            let pageIndex = selection.pages.first.map { doc.index(for: $0) } ?? 0
            let text = (context.string ?? term)
                .replacingOccurrences(of: "\n", with: " ")
                .trimmingCharacters(in: .whitespaces)
            return Result(selection: selection, pageIndex: pageIndex, context: text)
        }
        found.forEach { $0.color = UIColor.systemYellow.withAlphaComponent(0.55) }
        model.pdfView?.highlightedSelections = found
        searched = true
    }
}
