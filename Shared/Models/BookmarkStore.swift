import Foundation

/// A bookmark, or a folder of bookmarks and other folders.
struct BookmarkNode: Codable, Identifiable, Hashable, Sendable {
    var id = UUID()
    var title: String
    /// The page address. Folders have none.
    var url: URL?
    var tags: [String] = []
    var dateAdded: Date = .now
    /// Folders only: what they hold, in the user's order.
    var children: [BookmarkNode]?

    var isFolder: Bool { children != nil }

    static func folder(_ title: String, children: [BookmarkNode] = []) -> BookmarkNode {
        BookmarkNode(title: title, url: nil, children: children)
    }

    static func bookmark(_ title: String, url: URL, tags: [String] = []) -> BookmarkNode {
        BookmarkNode(title: title, url: url, tags: tags, children: nil)
    }
}

/// Something that was deleted, with the place it had.
struct RemovedBookmark: Sendable {
    let node: BookmarkNode
    let folderID: BookmarkNode.ID
    let index: Int
}

/// How a folder's contents can be sorted.
enum BookmarkSortOrder: String, CaseIterable, Identifiable, Sendable {
    case name, dateAdded, address

    var id: String { rawValue }

    var title: String {
        switch self {
        case .name: "Name"
        case .dateAdded: "Date Added"
        case .address: "Address"
        }
    }
}

/// The user's bookmarks: a tree of folders under one root, saved between launches.
///
/// Platform independent, so the Mac and iOS apps share it.
@MainActor
final class BookmarkStore: ObservableObject {

    static let shared = BookmarkStore()

    /// The top-level folder. Its children are what the Bookmarks menu lists.
    @Published private(set) var root: BookmarkNode { didSet { byAddress = nil } }
    /// The first bookmark for each address, made when it is first needed after a change.
    private var byAddress: [String: BookmarkNode]?

    private let file: JSONFileStore<BookmarkNode>
    /// Whether the saved file was there and could be read.
    var wasLoaded: Bool { file.wasLoaded }

    init(folder: URL? = nil) {
        file = JSONFileStore(name: "Bookmarks", folder: folder, keepsBackup: true)
        root = file.load() ?? .folder("Bookmarks")
    }

    // MARK: - Reading

    func node(_ id: BookmarkNode.ID) -> BookmarkNode? {
        Self.find(id, in: root)
    }

    /// The folder holding the given item.
    func parent(of id: BookmarkNode.ID) -> BookmarkNode? {
        Self.findParent(of: id, in: root)
    }

    /// The first bookmark for an address, if any.
    func bookmark(for url: URL?) -> BookmarkNode? {
        guard let url else { return nil }
        let index = byAddress ?? Dictionary(allBookmarks.compactMap { node in node.url.map { (Self.normalized($0), node) } },
                                            uniquingKeysWith: { first, _ in first })
        byAddress = index
        return index[Self.normalized(url)]
    }

    func isBookmarked(_ url: URL?) -> Bool { bookmark(for: url) != nil }

    /// Every bookmark, depth first.
    var allBookmarks: [BookmarkNode] {
        var result: [BookmarkNode] = []
        func walk(_ node: BookmarkNode) {
            for child in node.children ?? [] {
                if child.isFolder { walk(child) } else { result.append(child) }
            }
        }
        walk(root)
        return result
    }

    /// Every folder with its depth below the root (the root itself at depth 0).
    var allFolders: [(folder: BookmarkNode, depth: Int)] {
        var result: [(BookmarkNode, Int)] = []
        func walk(_ node: BookmarkNode, depth: Int) {
            result.append((node, depth))
            for child in node.children ?? [] where child.isFolder {
                walk(child, depth: depth + 1)
            }
        }
        walk(root, depth: 0)
        return result
    }

    /// Every tag in use, sorted.
    var allTags: [String] {
        Set(allBookmarks.flatMap(\.tags)).sorted { $0.localizedCaseInsensitiveCompare($1) == .orderedAscending }
    }

    // MARK: - Adding

    @discardableResult
    func addBookmark(title: String, url: URL, tags: [String] = [], to folderID: BookmarkNode.ID? = nil) -> BookmarkNode.ID {
        let node = BookmarkNode.bookmark(title.isEmpty ? AddressResolver.displayString(for: url) : title,
                                         url: url, tags: Self.clean(tags))
        insert(node, into: folderID ?? root.id)
        return node.id
    }

    @discardableResult
    func addFolder(title: String, in parentID: BookmarkNode.ID? = nil) -> BookmarkNode.ID {
        let node = BookmarkNode.folder(title.isEmpty ? "New Folder" : title)
        insert(node, into: parentID ?? root.id)
        return node.id
    }

    /// Adds what a bookmark file held, in a folder of its own so nothing already there changes.
    @discardableResult
    func addImported(_ nodes: [BookmarkNode], folderTitle: String) -> BookmarkNode.ID {
        let folder = BookmarkNode.folder(folderTitle, children: nodes)
        insert(folder, into: root.id)
        return folder.id
    }

    // MARK: - Editing

    /// Replaces everything, with what iCloud sync worked out.
    func replaceAll(with children: [BookmarkNode]) {
        guard children != root.children else { return }
        root.children = children
        persist()
    }

    func rename(_ id: BookmarkNode.ID, to title: String) {
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        update(id) { $0.title = trimmed }
    }

    func setURL(_ id: BookmarkNode.ID, to url: URL) {
        update(id) { if !$0.isFolder { $0.url = url } }
    }

    func setTags(_ id: BookmarkNode.ID, to tags: [String]) {
        update(id) { $0.tags = Self.clean(tags) }
    }

    /// Deletes items and all they hold. What this returns brings them back with `restore`.
    @discardableResult
    func delete(_ ids: Set<BookmarkNode.ID>) -> [RemovedBookmark] {
        var removed: [RemovedBookmark] = []
        func collect(_ folder: BookmarkNode) {
            for (index, child) in (folder.children ?? []).enumerated() {
                if ids.contains(child.id) {
                    removed.append(RemovedBookmark(node: child, folderID: folder.id, index: index))
                } else {
                    collect(child)
                }
            }
        }
        collect(root)
        guard !removed.isEmpty else { return [] }
        Self.remove(ids, from: &root)
        persist()
        return removed
    }

    /// Puts deleted items back in their places, or at the top level when their folder is gone.
    /// Nothing else changes, so whatever arrived from other devices since then stays.
    func restore(_ removed: [RemovedBookmark]) {
        for item in removed where node(item.node.id) == nil {
            let hasFolder = node(item.folderID)?.isFolder == true
            insert(item.node, into: hasFolder ? item.folderID : root.id, at: hasFolder ? item.index : nil)
        }
    }

    /// Deletes items so that ⌘Z brings them back, and ⇧⌘Z deletes them again.
    func delete(_ ids: Set<BookmarkNode.ID>, undoManager: UndoManager?) {
        allowUndo(of: delete(ids), with: undoManager)
    }

    func allowUndo(of removed: [RemovedBookmark], with undoManager: UndoManager?) {
        guard let undoManager, !removed.isEmpty else { return }
        undoManager.registerUndo(withTarget: self) { [weak undoManager] store in
            MainActor.assumeIsolated {
                store.restore(removed)
                guard let undoManager else { return }
                undoManager.registerUndo(withTarget: store) { [weak undoManager] store in
                    MainActor.assumeIsolated { store.delete(Set(removed.map(\.node.id)), undoManager: undoManager) }
                }
            }
        }
        undoManager.setActionName(removed.count == 1 ? "Delete" : "Delete \(removed.count) Items")
    }

    /// Moves an item into a folder, at the given position or at the end.
    /// A folder can't be moved into itself or anything inside it.
    func move(_ id: BookmarkNode.ID, to folderID: BookmarkNode.ID, at index: Int? = nil) {
        guard id != root.id, id != folderID, let node = node(id),
              let target = self.node(folderID), target.isFolder,
              Self.find(folderID, in: node) == nil else { return }
        Self.remove([id], from: &root)
        insert(node, into: folderID, at: index)
    }

    /// Reorders the contents of one folder, for drag and drop.
    func moveChildren(of folderID: BookmarkNode.ID, fromOffsets source: IndexSet, toOffset destination: Int) {
        update(folderID) { $0.children?.reorder(fromOffsets: source, toOffset: destination) }
    }

    /// Sorts one folder's contents for good, folders first. The user can still reorder afterwards.
    func sort(_ folderID: BookmarkNode.ID, by order: BookmarkSortOrder) {
        update(folderID) { folder in
            folder.children?.sort { a, b in
                if a.isFolder != b.isFolder { return a.isFolder }
                switch order {
                case .name:
                    return a.title.localizedStandardCompare(b.title) == .orderedAscending
                case .dateAdded:
                    return a.dateAdded > b.dateAdded
                case .address:
                    return (a.url?.absoluteString ?? a.title).localizedStandardCompare(b.url?.absoluteString ?? b.title) == .orderedAscending
                }
            }
        }
    }

    // MARK: - Private

    private func insert(_ node: BookmarkNode, into folderID: BookmarkNode.ID, at index: Int? = nil) {
        update(folderID) { folder in
            guard folder.children != nil else { return }
            let position = min(index ?? folder.children!.count, folder.children!.count)
            folder.children!.insert(node, at: position)
        }
    }

    private func update(_ id: BookmarkNode.ID, _ change: (inout BookmarkNode) -> Void) {
        if Self.modify(id, in: &root, change) { persist() }
    }

    private func persist() { file.save(root) }

    /// Writes a change that is still waiting to be saved.
    func flush() { file.flush() }

    private static func find(_ id: BookmarkNode.ID, in node: BookmarkNode) -> BookmarkNode? {
        if node.id == id { return node }
        for child in node.children ?? [] {
            if let found = find(id, in: child) { return found }
        }
        return nil
    }

    private static func findParent(of id: BookmarkNode.ID, in node: BookmarkNode) -> BookmarkNode? {
        for child in node.children ?? [] {
            if child.id == id { return node }
            if let found = findParent(of: id, in: child) { return found }
        }
        return nil
    }

    @discardableResult
    private static func modify(_ id: BookmarkNode.ID, in node: inout BookmarkNode, _ change: (inout BookmarkNode) -> Void) -> Bool {
        if node.id == id {
            change(&node)
            return true
        }
        guard node.children != nil else { return false }
        for index in node.children!.indices where modify(id, in: &node.children![index], change) {
            return true
        }
        return false
    }

    private static func remove(_ ids: Set<BookmarkNode.ID>, from node: inout BookmarkNode) {
        guard node.children != nil else { return }
        node.children!.removeAll { ids.contains($0.id) }
        for index in node.children!.indices {
            remove(ids, from: &node.children![index])
        }
    }

    private static func clean(_ tags: [String]) -> [String] {
        var seen = Set<String>()
        return tags
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty && seen.insert($0.lowercased()).inserted }
    }

    /// The same for `https://apple.com`, `https://www.apple.com/` and `http://apple.com`, since
    /// sites often redirect between them.
    private static func normalized(_ url: URL) -> String {
        guard var components = URLComponents(url: url, resolvingAgainstBaseURL: false) else {
            return url.absoluteString
        }
        if components.scheme == "http" { components.scheme = "https" }
        if let host = components.host?.lowercased() {
            components.host = host.hasPrefix("www.") ? String(host.dropFirst(4)) : host
        }
        if components.path.hasSuffix("/") { components.path.removeLast() }
        components.fragment = nil
        return components.string ?? url.absoluteString
    }
}
