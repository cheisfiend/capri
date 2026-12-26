import SwiftUI

/// What the Bookmarks page lists: every bookmark, one folder, or everything with a tag.
enum BookmarkScope: Hashable {
    case all
    case folder(BookmarkNode.ID)
    case tag(String)
}

/// The full Bookmarks page: folders and tags in a sidebar, the selected folder's contents
/// on the right, with adding, renaming, tagging, moving, sorting and deleting.
struct BookmarksPage: View {
    let open: (URL) -> Void
    let openInNewTab: (URL) -> Void

    @ObservedObject private var store = BookmarkStore.shared
    @Environment(\.undoManager) private var undoManager
    @State private var scope: BookmarkScope?
    @State private var query = ""
    @State private var selection = Set<BookmarkNode.ID>()
    @State private var renamingID: BookmarkNode.ID?
    @State private var renameText = ""
    /// True while naming a folder that was just created, so Cancel removes it again.
    @State private var renameIsNew = false
    @State private var editing: BookmarkDraft?
    @State private var pendingDelete: Set<BookmarkNode.ID>?

    private var currentScope: BookmarkScope { scope ?? .folder(store.root.id) }

    /// The folder new items go into: the one on screen, or the top level.
    private var currentFolderID: BookmarkNode.ID {
        if case .folder(let id) = currentScope, store.node(id)?.isFolder == true { return id }
        return store.root.id
    }

    private var canReorder: Bool {
        if case .folder = currentScope { return query.isEmpty }
        return false
    }

    var body: some View {
        InternalPageScaffold(title: "Bookmarks", symbolName: "book") {
            PageSearchField(prompt: "Search Bookmarks", text: $query)
            Button {
                newFolder()
            } label: {
                Label("New Folder", systemImage: "folder.badge.plus")
            }
            .help("New Folder")
            Button {
                editing = BookmarkDraft(title: "", address: "", folderID: currentFolderID)
            } label: {
                Label("Add Bookmark", systemImage: "plus")
            }
            .help("Add Bookmark")
            Menu {
                ForEach(BookmarkSortOrder.allCases) { order in
                    Button("Sort by \(order.title)") { store.sort(currentFolderID, by: order) }
                }
            } label: {
                Label("Sort", systemImage: "arrow.up.arrow.down")
            }
            .menuStyle(.button)
            .fixedSize()
            .help("Sort This Folder")
            .disabled(!canReorder)
        } content: {
            HStack(spacing: 0) {
                sidebar
                    .frame(width: 230)
                Divider()
                contents
            }
            .frame(maxWidth: 1100)
        }
        .sheet(item: $editing) { draft in
            BookmarkEditorSheet(draft: draft) { store.allowUndo(of: $0, with: undoManager) }
        }
        // ⌘Z on another page shouldn't change bookmarks out of sight.
        .onDisappear { undoManager?.removeAllActions(withTarget: store) }
        .confirmationDialog(
            deleteTitle,
            isPresented: Binding(get: { pendingDelete != nil }, set: { if !$0 { pendingDelete = nil } }),
            titleVisibility: .visible
        ) {
            Button("Delete", role: .destructive) {
                if let ids = pendingDelete {
                    store.delete(ids, undoManager: undoManager)
                    selection.subtract(ids)
                }
            }
        } message: {
            Text("While this page is open, you can bring it back with ⌘Z.")
        }
        .alert(
            renameIsNew ? "New Folder" : "Rename",
            isPresented: Binding(get: { renamingID != nil }, set: { if !$0 { renamingID = nil } })
        ) {
            TextField("Name", text: $renameText)
            Button(renameIsNew ? "Create" : "Rename") { commitRename() }
            Button("Cancel", role: .cancel) {
                if renameIsNew, let id = renamingID { store.delete([id]) }
                renamingID = nil
            }
        } message: {
            Text(renameIsNew ? "Name the new folder." : "Enter a new name.")
        }
        .onChange(of: scope) { _, _ in selection = [] }
        .onAppear {
            if scope == nil { scope = .folder(store.root.id) }
        }
    }

    // MARK: - Sidebar

    private var sidebar: some View {
        List(selection: $scope) {
            Section("Library") {
                Label("All Bookmarks", systemImage: "bookmark")
                    .tag(BookmarkScope.all)
            }
            Section("Folders") {
                OutlineGroup([FolderItem(store.root, isRoot: true)], children: \.children) { item in
                    Label(item.title, systemImage: item.isRoot ? "books.vertical" : "folder")
                        .tag(BookmarkScope.folder(item.id))
                        .dropDestination(for: String.self) { ids, _ in
                            moveDropped(ids, to: item.id)
                        }
                }
            }
            if !store.allTags.isEmpty {
                Section("Tags") {
                    ForEach(store.allTags, id: \.self) { tag in
                        Label(tag, systemImage: "tag")
                            .tag(BookmarkScope.tag(tag))
                    }
                }
            }
        }
        .listStyle(.sidebar)
        .scrollContentBackground(.hidden)
    }

    // MARK: - Contents

    private var items: [BookmarkNode] {
        let trimmed = query.trimmingCharacters(in: .whitespaces)
        if !trimmed.isEmpty {
            return store.allBookmarks.filter {
                $0.title.localizedCaseInsensitiveContains(trimmed)
                    || ($0.url?.absoluteString.localizedCaseInsensitiveContains(trimmed) ?? false)
                    || $0.tags.contains { $0.localizedCaseInsensitiveContains(trimmed) }
            }
        }
        switch currentScope {
        case .all:
            return store.allBookmarks
        case .tag(let tag):
            return store.allBookmarks.filter { $0.tags.contains(tag) }
        case .folder(let id):
            return store.node(id)?.children ?? []
        }
    }

    private var scopeTitle: String {
        if !query.isEmpty { return "Results" }
        switch currentScope {
        case .all: return "All Bookmarks"
        case .tag(let tag): return "Tagged “\(tag)”"
        case .folder(let id): return store.node(id)?.title ?? "Bookmarks"
        }
    }

    private var contents: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text(scopeTitle)
                    .font(.system(size: 15, weight: .semibold))
                Spacer()
                Text("\(items.count) \(items.count == 1 ? "item" : "items")")
                    .font(.system(size: 12))
                    .foregroundStyle(.tertiary)
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 12)

            if items.isEmpty {
                emptyState
            } else {
                List(selection: $selection) {
                    ForEach(items) { node in
                        row(for: node)
                            .tag(node.id)
                            .draggable(node.id.uuidString)
                    }
                    .onMove(perform: canReorder ? { source, destination in
                        store.moveChildren(of: currentFolderID, fromOffsets: source, toOffset: destination)
                    } : nil)
                }
                .listStyle(.inset)
                .scrollContentBackground(.hidden)
                .contextMenu(forSelectionType: BookmarkNode.ID.self) { ids in
                    contextMenu(for: ids)
                } primaryAction: { ids in
                    activate(ids)
                }
                .onDeleteCommand {
                    if !selection.isEmpty { pendingDelete = selection }
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
    }

    private var emptyState: some View {
        VStack(spacing: 10) {
            Image(systemName: query.isEmpty ? "book" : "magnifyingglass")
                .font(.system(size: 34, weight: .light))
                .foregroundStyle(.tertiary)
            Text(query.isEmpty ? "Nothing Here Yet" : "No Results")
                .font(.title3.weight(.medium))
            Text(query.isEmpty
                 ? "Press ⌘D on any page to bookmark it, or add one with the + button."
                 : "No bookmarks match “\(query)”.")
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
        }
        .padding(40)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func row(for node: BookmarkNode) -> some View {
        HStack(spacing: 10) {
            if node.isFolder {
                Image(systemName: "folder.fill")
                    .foregroundStyle(.tint)
                    .frame(width: 18)
            } else {
                FaviconView(url: node.url, size: 18)
            }

            VStack(alignment: .leading, spacing: 2) {
                Text(node.title)
                    .font(.system(size: 13))
                    .lineLimit(1)
                if node.isFolder {
                    Text("\(node.children?.count ?? 0) items")
                        .font(.system(size: 11))
                        .foregroundStyle(.tertiary)
                } else if let url = node.url {
                    Text(AddressResolver.displayString(for: url))
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
            }

            Spacer(minLength: 8)

            HStack(spacing: 4) {
                ForEach(node.tags.prefix(3), id: \.self) { tag in
                    TagChip(text: tag)
                }
                if node.tags.count > 3 {
                    Text("+\(node.tags.count - 3)")
                        .font(.system(size: 11))
                        .foregroundStyle(.tertiary)
                }
            }

            Text(node.dateAdded, format: .dateTime.month(.abbreviated).day().year())
                .font(.system(size: 11).monospacedDigit())
                .foregroundStyle(.tertiary)
                .frame(width: 90, alignment: .trailing)
        }
        .padding(.vertical, 4)
        .help(node.url?.absoluteString ?? node.title)
    }

    @ViewBuilder
    private func contextMenu(for ids: Set<BookmarkNode.ID>) -> some View {
        let nodes = ids.compactMap { store.node($0) }
        let bookmarks = nodes.filter { !$0.isFolder }
        if nodes.count == 1, let node = nodes.first {
            if node.isFolder {
                Button("Open Folder") { scope = .folder(node.id) }
                Button("Open All in New Tabs") { openAll(in: node) }
                    .disabled((node.children ?? []).allSatisfy(\.isFolder))
            } else if let url = node.url {
                Button("Open") { open(url) }
                Button("Open in New Tab") { openInNewTab(url) }
            }
            Divider()
            Button("Rename") { startRename(node) }
            if !node.isFolder {
                Button("Edit…") { editing = .forExisting(node) }
                Button("Edit Tags…") { editing = .forExisting(node) }
            } else {
                Button("New Folder Inside") { newFolder(in: node.id) }
            }
        } else if !bookmarks.isEmpty {
            Button("Open \(bookmarks.count) in New Tabs") {
                bookmarks.compactMap(\.url).forEach(openInNewTab)
            }
        }
        if !nodes.isEmpty {
            Menu("Move To") {
                ForEach(store.allFolders, id: \.folder.id) { item in
                    Button(String(repeating: "    ", count: item.depth) + item.folder.title) {
                        for node in nodes { store.move(node.id, to: item.folder.id) }
                    }
                    .disabled(nodes.contains { $0.id == item.folder.id })
                }
            }
        }
        if nodes.count == 1, let url = nodes.first?.url {
            Button("Copy Link") {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(url.absoluteString, forType: .string)
            }
        }
        if !nodes.isEmpty {
            Divider()
            Button("Delete", role: .destructive) { pendingDelete = ids }
        }
    }

    private var deleteTitle: String {
        let count = pendingDelete?.count ?? 0
        let folders = (pendingDelete ?? []).compactMap { store.node($0) }.filter(\.isFolder)
        if count == 1, let folder = folders.first {
            return "Delete the folder “\(folder.title)” and everything in it?"
        }
        return count == 1 ? "Delete this bookmark?" : "Delete \(count) items?"
    }

    // MARK: - Actions

    private func activate(_ ids: Set<BookmarkNode.ID>) {
        guard ids.count == 1, let node = ids.first.flatMap({ store.node($0) }) else { return }
        if node.isFolder {
            scope = .folder(node.id)
        } else if let url = node.url {
            open(url)
        }
    }

    private func openAll(in folder: BookmarkNode) {
        for child in folder.children ?? [] {
            if let url = child.url { openInNewTab(url) }
        }
    }

    private func newFolder(in parentID: BookmarkNode.ID? = nil) {
        let parent = parentID ?? currentFolderID
        let id = store.addFolder(title: "New Folder", in: parent)
        selection = [id]
        if let node = store.node(id) { startRename(node, isNew: true) }
    }

    private func startRename(_ node: BookmarkNode, isNew: Bool = false) {
        renameText = node.title
        renameIsNew = isNew
        renamingID = node.id
    }

    private func commitRename() {
        if let id = renamingID { store.rename(id, to: renameText) }
        renamingID = nil
    }

    private func moveDropped(_ ids: [String], to folderID: BookmarkNode.ID) -> Bool {
        let uuids = ids.compactMap(UUID.init(uuidString:))
        guard !uuids.isEmpty else { return false }
        for id in uuids { store.move(id, to: folderID) }
        return true
    }
}

/// A folder in the sidebar's outline. `children` is nil when it has no subfolders,
/// so the outline shows no disclosure arrow for it.
private struct FolderItem: Identifiable, Hashable {
    let id: BookmarkNode.ID
    let title: String
    let isRoot: Bool
    let children: [FolderItem]?

    init(_ node: BookmarkNode, isRoot: Bool = false) {
        id = node.id
        title = isRoot ? "Bookmarks Menu" : node.title
        self.isRoot = isRoot
        let folders = (node.children ?? []).filter(\.isFolder).map { FolderItem($0) }
        children = folders.isEmpty ? nil : folders
    }
}
