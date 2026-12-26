import SwiftUI

/// What the bookmark sheet is adding or editing.
struct BookmarkDraft: Identifiable {
    let id = UUID()
    /// Set when editing an existing bookmark.
    var existingID: BookmarkNode.ID?
    var title: String
    var address: String
    var folderID: BookmarkNode.ID?
    var tags: [String] = []
    /// The address as saved, which may be of a kind that can't be typed.
    var savedURL: URL?

    /// The address to save, or nil while the text isn't one. A search is never what is meant here.
    var url: URL? {
        if let savedURL, address == savedURL.absoluteString { return savedURL }
        return AddressResolver.address(for: address)
    }

    /// A draft for the page on screen: editing its bookmark if it has one, else adding one.
    @MainActor
    static func forPage(url: URL, title: String) -> BookmarkDraft {
        let store = BookmarkStore.shared
        if let existing = store.bookmark(for: url) {
            return BookmarkDraft(existingID: existing.id, title: existing.title, address: (existing.url ?? url).absoluteString,
                                 folderID: store.parent(of: existing.id)?.id, tags: existing.tags, savedURL: existing.url)
        }
        return BookmarkDraft(title: title, address: url.absoluteString, folderID: store.root.id)
    }

    @MainActor
    static func forExisting(_ node: BookmarkNode) -> BookmarkDraft {
        let store = BookmarkStore.shared
        return BookmarkDraft(existingID: node.id, title: node.title, address: node.url?.absoluteString ?? "",
                             folderID: store.parent(of: node.id)?.id, tags: node.tags, savedURL: node.url)
    }
}

/// The sheet for adding a bookmark or changing one: name, address, folder and tags.
struct BookmarkEditorSheet: View {
    @State var draft: BookmarkDraft
    /// Told what was deleted, so the caller can offer to bring it back.
    let onDelete: ([RemovedBookmark]) -> Void
    @ObservedObject private var store = BookmarkStore.shared
    @Environment(\.dismiss) private var dismiss

    private var isEditing: Bool { draft.existingID != nil }
    /// A tag typed without pressing Return, which still counts when saving.
    @State private var pendingTag = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text(isEditing ? "Edit Bookmark" : "Add Bookmark")
                .font(.headline)

            Form {
                TextField("Name", text: $draft.title)
                TextField("Address", text: $draft.address)
                Picker("Folder", selection: Binding(
                    get: { draft.folderID ?? store.root.id },
                    set: { draft.folderID = $0 }
                )) {
                    ForEach(store.allFolders, id: \.folder.id) { item in
                        Text(String(repeating: "    ", count: item.depth) + item.folder.title)
                            .tag(item.folder.id)
                    }
                }
                LabeledContent("Tags") {
                    TagEditor(tags: $draft.tags, newTag: $pendingTag, suggestions: store.allTags)
                }
            }
            .formStyle(.columns)

            HStack {
                if let id = draft.existingID {
                    Button("Remove Bookmark", role: .destructive) {
                        onDelete(store.delete([id]))
                        dismiss()
                    }
                }
                Spacer()
                Button("Cancel", role: .cancel) { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Button(isEditing ? "Save" : "Add") { save() }
                    .keyboardShortcut(.defaultAction)
                    .disabled(draft.url == nil)
            }
        }
        .padding(20)
        .frame(width: 440)
    }

    private func save() {
        guard let url = draft.url else { return }
        draft.tags.add(typed: pendingTag)
        let folder = draft.folderID ?? store.root.id
        if let id = draft.existingID {
            store.rename(id, to: draft.title)
            store.setURL(id, to: url)
            store.setTags(id, to: draft.tags)
            if store.parent(of: id)?.id != folder { store.move(id, to: folder) }
        } else {
            store.addBookmark(title: draft.title, url: url, tags: draft.tags, to: folder)
        }
        dismiss()
    }
}

/// Edits a list of tags: chips that can be removed, a field to type new ones,
/// and existing tags to pick from.
struct TagEditor: View {
    @Binding var tags: [String]
    @Binding var newTag: String
    var suggestions: [String] = []

    private var unusedSuggestions: [String] {
        suggestions.filter { suggestion in !tags.contains { $0.caseInsensitiveCompare(suggestion) == .orderedSame } }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if !tags.isEmpty {
                FlowLayout(spacing: 6) {
                    ForEach(tags, id: \.self) { tag in
                        TagChip(text: tag, systemImage: "xmark") {
                            tags.removeAll { $0 == tag }
                        }
                    }
                }
            }
            TextField("Tags", text: $newTag, prompt: Text("Add a tag and press Return"))
                .labelsHidden()
                .onSubmit(addTyped)
            if !unusedSuggestions.isEmpty {
                FlowLayout(spacing: 6) {
                    ForEach(unusedSuggestions.prefix(12), id: \.self) { tag in
                        TagChip(text: tag, systemImage: "plus", isSuggestion: true) {
                            tags.append(tag)
                        }
                    }
                }
            }
        }
    }

    private func addTyped() {
        tags.add(typed: newTag)
        newTag = ""
    }
}

private extension [String] {
    /// Adds the tags in a comma-separated text, leaving out the ones already there.
    mutating func add(typed text: String) {
        for part in text.split(separator: ",").map({ $0.trimmingCharacters(in: .whitespaces) })
        where !part.isEmpty && !contains(where: { $0.caseInsensitiveCompare(part) == .orderedSame }) {
            append(part)
        }
    }
}

/// A small rounded tag label, optionally with a button.
struct TagChip: View {
    let text: String
    var systemImage: String?
    var isSuggestion = false
    var action: (() -> Void)?

    var body: some View {
        HStack(spacing: 4) {
            Text(text)
            if let systemImage, let action {
                Button(action: action) {
                    Image(systemName: systemImage)
                        .font(.system(size: 8, weight: .bold))
                }
                .buttonStyle(.plain)
                .help(isSuggestion ? "Add Tag" : "Remove Tag")
            }
        }
        .font(.system(size: 11, weight: .medium))
        .foregroundStyle(isSuggestion ? AnyShapeStyle(.secondary) : AnyShapeStyle(.tint))
        .padding(.horizontal, 8)
        .padding(.vertical, 3)
        .background(
            Capsule().fill(isSuggestion ? Color.primary.opacity(0.06) : Color.accentColor.opacity(0.14))
        )
    }
}

/// Lays children out in rows, wrapping to a new row when one is full.
struct FlowLayout: Layout {
    var spacing: CGFloat = 6

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.width ?? .infinity
        var x: CGFloat = 0, y: CGFloat = 0, rowHeight: CGFloat = 0, maxX: CGFloat = 0
        for view in subviews {
            let size = view.sizeThatFits(.unspecified)
            if x > 0, x + size.width > width {
                x = 0
                y += rowHeight + spacing
                rowHeight = 0
            }
            x += size.width + spacing
            maxX = max(maxX, x - spacing)
            rowHeight = max(rowHeight, size.height)
        }
        return CGSize(width: maxX, height: y + rowHeight)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var x = bounds.minX, y = bounds.minY, rowHeight: CGFloat = 0
        for view in subviews {
            let size = view.sizeThatFits(.unspecified)
            if x > bounds.minX, x + size.width > bounds.maxX {
                x = bounds.minX
                y += rowHeight + spacing
                rowHeight = 0
            }
            view.place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(size))
            x += size.width + spacing
            rowHeight = max(rowHeight, size.height)
        }
    }
}
