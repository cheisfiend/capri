import SwiftUI
import UniformTypeIdentifiers

/// Typing an address or a search, with suggestions as on the Mac.
struct AddressSheet: View {
    @ObservedObject var model: BrowserModel
    @StateObject private var suggester = AddressSuggester()
    @State private var text = ""
    @FocusState private var isFocused: Bool
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                if suggester.isActive {
                    Button { model.open(typed: text) } label: {
                        Label(suggester.query, systemImage: AddressResolver.address(for: text) == nil ? "magnifyingglass" : "globe").lineLimit(1)
                    }
                    ForEach(suggester.suggestions) { suggestion in
                        Button { model.open(suggestion) } label: {
                            Label {
                                VStack(alignment: .leading) {
                                    Text(suggestion.title).lineLimit(1)
                                    Text(suggestion.source == .search ? "Web Search" : AddressResolver.displayString(for: suggestion.url)).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                                }
                            } icon: { Image(systemName: suggestion.symbol) }
                        }
                    }
                }
            }
            .buttonStyle(.plain)
            .safeAreaInset(edge: .top) {
                HStack {
                    TextField("Search or type an address", text: $text)
                        .textFieldStyle(.plain)
                        .keyboardType(.webSearch)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .submitLabel(.go)
                        .focused($isFocused)
                        .onSubmit { model.open(typed: text) }
                    if !text.isEmpty {
                        Button { text = "" } label: { Image(systemName: "xmark.circle.fill") }
                            .foregroundStyle(.secondary)
                            .accessibilityLabel("Clear")
                    }
                }
                .padding(.horizontal, 16)
                .frame(height: 48)
                .glassSurface(cornerRadius: 24)
                .padding(.horizontal)
            }
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } } }
            .navigationBarTitleDisplayMode(.inline)
        }
        .onAppear {
            model.gatherSuggestions(for: suggester)
            text = model.selectedTab?.displayURL?.absoluteString ?? ""
            isFocused = true
        }
        .onReceive(NotificationCenter.default.publisher(for: UITextField.textDidBeginEditingNotification)) { note in
            // Typing replaces the old address.
            let field = note.object as? UITextField
            DispatchQueue.main.async { field?.selectAll(nil) }
        }
        .onChange(of: text) { _, text in
            if text != model.selectedTab?.displayURL?.absoluteString { suggester.update(text) }
        }
        .onDisappear { suggester.end() }
    }
}

private extension AddressSuggestion {
    var symbol: String {
        switch source {
        case .tab: "square.on.square"
        case .bookmark: "star"
        case .search: "magnifyingglass"
        default: "clock"
        }
    }
}

// MARK: - Bookmarks

struct BookmarksSheet: View {
    @ObservedObject var model: BrowserModel
    @ObservedObject private var store = BookmarkStore.shared
    @State private var isImporting = false
    @State private var isExporting = false
    @State private var message: String?

    var body: some View {
        NavigationStack {
            FolderList(model: model, folderID: store.root.id)
                .navigationDestination(for: BookmarkNode.ID.self) { FolderList(model: model, folderID: $0) }
                .toolbar {
                    DoneButton()
                    ToolbarItem(placement: .topBarLeading) {
                        Menu {
                            Button("Import Bookmarks…", systemImage: "square.and.arrow.down") { isImporting = true }
                            Button("Export Bookmarks…", systemImage: "square.and.arrow.up") { isExporting = true }
                                .disabled((store.root.children ?? []).isEmpty)
                        } label: { Label("More", systemImage: "ellipsis") }
                    }
                }
        }
        .fileImporter(isPresented: $isImporting, allowedContentTypes: [.html]) { result in
            if case .success(let url) = result { Task { await importBookmarks(from: url) } }
        }
        .fileExporter(isPresented: $isExporting, document: BookmarkFile(text: isExporting ? BookmarkHTML.export(store.root) : ""),
                      contentType: .html, defaultFilename: "Capri Bookmarks") { result in
            if case .failure(let error) = result { message = error.localizedDescription }
        }
        .alert("Bookmarks", isPresented: Binding(get: { message != nil }, set: { if !$0 { message = nil } })) {
            Button("OK") {}
        } message: { Text(message ?? "") }
    }

    private func importBookmarks(from url: URL) async {
        let imported = await Task.detached {
            let isScoped = url.startAccessingSecurityScopedResource()
            defer { if isScoped { url.stopAccessingSecurityScopedResource() } }
            return (try? Data(contentsOf: url)).flatMap(BookmarkHTML.read)
        }.value
        guard let imported, !imported.nodes.isEmpty else {
            message = "Capri found no bookmarks in “\(url.lastPathComponent)”."
            return
        }
        store.addImported(imported.nodes, folderTitle: "Imported Bookmarks")
        message = "\(imported.bookmarkCount) imported."
            + (imported.skippedCount > 0 ? " \(imported.skippedCount) left out, because they aren't web addresses." : "")
    }
}

/// A bookmarks file, for saving it where the user chooses.
private struct BookmarkFile: FileDocument {
    static let readableContentTypes: [UTType] = [.html]
    var text: String
    init(text: String) { self.text = text }
    init(configuration: ReadConfiguration) throws { text = "" }
    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper { FileWrapper(regularFileWithContents: Data(text.utf8)) }
}

private struct FolderList: View {
    @ObservedObject var model: BrowserModel
    let folderID: BookmarkNode.ID
    @ObservedObject private var store = BookmarkStore.shared
    @State private var renaming: BookmarkNode?
    @State private var deleting: BookmarkNode?
    @State private var newTitle = ""

    var body: some View {
        let folder = store.node(folderID), children = folder?.children ?? []
        List {
            ForEach(children) { node in
                Group {
                    if node.isFolder {
                        NavigationLink(value: node.id) { Label(node.title, systemImage: "folder") }
                    } else {
                        Button { if let url = node.url { model.open(url) } } label: {
                            HStack(spacing: 10) {
                                SiteIconView(data: FaviconStore.shared.iconData(for: node.url))
                                Text(node.title).lineLimit(1)
                            }
                        }
                        .buttonStyle(.plain)
                    }
                }
                .swipeActions {
                    // A folder can hold a lot, so that gets a question first.
                    Button("Delete", role: node.isFolder ? nil : .destructive) {
                        if node.children?.isEmpty == false { deleting = node } else { store.delete([node.id]) }
                    }
                    .tint(.red)
                    Button("Rename") {
                        newTitle = node.title
                        renaming = node
                    }
                }
            }
            .onMove { store.moveChildren(of: folderID, fromOffsets: $0, toOffset: $1) }
        }
        .overlay {
            if children.isEmpty { ContentUnavailableView("No Bookmarks", systemImage: "book") }
        }
        .navigationTitle(folder?.title ?? "Bookmarks")
        .navigationBarTitleDisplayMode(.inline)
        .alert("Delete Folder?", isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } }), presenting: deleting) { node in
            Button("Delete", role: .destructive) { store.delete([node.id]) }
            Button("Cancel", role: .cancel) {}
        } message: { node in
            Text("“\(node.title)” and everything in it will be deleted.")
        }
        .alert("Rename", isPresented: Binding(get: { renaming != nil }, set: { if !$0 { renaming = nil } }), presenting: renaming) { node in
            TextField("Name", text: $newTitle)
            Button("Rename") { store.rename(node.id, to: newTitle) }
            Button("Cancel", role: .cancel) {}
        }
    }
}

// MARK: - History

struct HistorySheet: View {
    @ObservedObject var model: BrowserModel
    @ObservedObject private var store = HistoryStore.shared
    @State private var query = ""
    @State private var isClearing = false

    var body: some View {
        NavigationStack {
            // The list only draws what is on screen, but a cap keeps grouping by day quick.
            let days = Dictionary(grouping: store.search(query).prefix(2_000)) { Calendar.current.startOfDay(for: $0.visitedAt) }
            List {
                ForEach(days.keys.sorted(by: >), id: \.self) { day in
                    Section(day.formatted(date: .complete, time: .omitted)) {
                        ForEach(days[day] ?? []) { visit in
                            Button { model.open(visit.url) } label: {
                                VStack(alignment: .leading) {
                                    Text(visit.title.isEmpty ? AddressResolver.displayString(for: visit.url) : visit.title).lineLimit(1)
                                    Text(AddressResolver.displayString(for: visit.url)).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                                }
                            }
                            .buttonStyle(.plain)
                            .swipeActions { Button("Delete", role: .destructive) { BrowsingData.removeVisits([visit.id]) } }
                        }
                    }
                }
            }
            .overlay { if days.isEmpty { ContentUnavailableView("No History", systemImage: "clock") } }
            .searchable(text: $query, prompt: "Search History")
            .navigationTitle("History")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                DoneButton()
                ToolbarItem(placement: .topBarLeading) { Button("Clear…") { isClearing = true }.disabled(store.entries.isEmpty) }
            }
            .confirmationDialog("Clear all history?", isPresented: $isClearing, titleVisibility: .visible) {
                Button("Clear History", role: .destructive) { BrowsingData.clearHistory(since: nil) }
            } message: {
                Text(CloudSync.shared.isOn ? "It is also cleared on your other devices that sync. This can't be undone." : "This can't be undone.")
            }
        }
    }
}
