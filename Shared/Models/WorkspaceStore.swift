import Foundation

/// A named set of tabs that is kept until the user deletes it.
struct Workspace: Codable, Identifiable, Equatable, Sendable {
    var id = UUID()
    var name: String
    var symbol = Workspace.symbols[0]
    var tabs: [SavedTab] = []
    var selectedIndex = 0

    /// The icons to choose from.
    static let symbols = [
        "square.stack", "briefcase", "house", "book", "cart", "airplane", "gamecontroller",
        "paintbrush", "music.note", "graduationcap", "heart", "leaf",
    ]
}

/// Every workspace, shared by all windows. A workspace is open in one window at a time.
///
/// Workspaces are made on purpose, like bookmarks, so they stay when history is cleared.
@MainActor
final class WorkspaceStore: ObservableObject {

    static var shared = WorkspaceStore()

    @Published private(set) var workspaces: [Workspace]

    private let file: JSONFileStore<[Workspace]>
    /// Whether the saved file was there and could be read.
    var wasLoaded: Bool { file.wasLoaded }
    private var holders: [Workspace.ID: WeakTabStore] = [:]
    private struct WeakTabStore { weak var tabs: TabStore? }

    /// Called when a window lets go of a workspace.
    var onRelease: (@MainActor () -> Void)?

    init(folder: URL? = nil) {
        file = JSONFileStore(name: "Workspaces", folder: folder)
        workspaces = file.load() ?? []
    }

    subscript(id: Workspace.ID) -> Workspace? { workspaces.first { $0.id == id } }

    @discardableResult
    func add(name: String, symbol: String = Workspace.symbols[0], tabs: [SavedTab] = []) -> Workspace {
        let workspace = Workspace(name: Self.cleaned(name), symbol: symbol, tabs: tabs)
        workspaces.append(workspace)
        file.save(workspaces)
        return workspace
    }

    func edit(_ id: Workspace.ID, name: String, symbol: String) {
        change(id) { $0.name = Self.cleaned(name); $0.symbol = symbol }
    }

    /// Records the tabs of a workspace as they are now.
    func update(_ id: Workspace.ID, tabs: [SavedTab], selectedIndex: Int) {
        change(id) { $0.tabs = tabs; $0.selectedIndex = selectedIndex }
    }

    /// Adds a tab to a workspace that no window has open.
    func add(_ tab: SavedTab, to id: Workspace.ID) {
        change(id) { $0.tabs.append(tab) }
    }

    /// Deletes a workspace. The window that has it open goes back to its own tabs.
    /// What this returns brings it back with `restore`.
    @discardableResult
    func remove(_ id: Workspace.ID) -> (workspace: Workspace, index: Int)? {
        // The window writes down the tabs as they are now while it lets go.
        holders.removeValue(forKey: id)?.tabs?.discard(workspace: id)
        guard let index = workspaces.firstIndex(where: { $0.id == id }) else { return nil }
        let workspace = workspaces.remove(at: index)
        file.save(workspaces)
        return (workspace, index)
    }

    func restore(_ workspace: Workspace, at index: Int) {
        guard self[workspace.id] == nil else { return }
        workspaces.insert(workspace, at: min(index, workspaces.count))
        file.save(workspaces)
    }

    /// Adds or replaces workspaces that came from another device.
    func merge(_ incoming: [Workspace]) {
        for workspace in incoming {
            if let index = workspaces.firstIndex(where: { $0.id == workspace.id }) {
                workspaces[index] = workspace
            } else {
                workspaces.append(workspace)
            }
        }
        if !incoming.isEmpty { file.save(workspaces) }
    }

    /// Writes a change that is still waiting to be saved.
    func flush() { file.flush() }

    private func change(_ id: Workspace.ID, _ edit: (inout Workspace) -> Void) {
        guard let index = workspaces.firstIndex(where: { $0.id == id }) else { return }
        var changed = workspaces[index]
        edit(&changed)
        // Windows report their tabs often; most of the time nothing is new.
        guard changed != workspaces[index] else { return }
        workspaces[index] = changed
        file.save(workspaces)
    }

    private static func cleaned(_ name: String) -> String {
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        return name.isEmpty ? "Workspace" : name
    }

    // MARK: - Which window has it

    /// The window whose tabs include the workspace, on screen or put aside.
    func holder(of id: Workspace.ID) -> TabStore? { holders[id]?.tabs }

    func setHolder(_ tabs: TabStore?, of id: Workspace.ID) {
        holders[id] = tabs.map { WeakTabStore(tabs: $0) }
        if tabs == nil { onRelease?() }
    }
}
