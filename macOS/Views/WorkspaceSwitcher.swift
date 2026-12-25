import SwiftUI

/// The row of workspaces at the foot of the side panel. It only shows once there is a workspace,
/// so the panel stays as quiet as before for people who don't use them.
struct WorkspaceSwitcher: View {
    @ObservedObject var state: BrowserWindowState
    @ObservedObject private var store = WorkspaceStore.shared

    var body: some View {
        if !store.workspaces.isEmpty && !state.isPrivate {
            HStack(spacing: 2) {
                ScrollView(.horizontal) {
                    HStack(spacing: 2) {
                        WorkspaceButton(name: BrowserWindowState.ownTabsName, symbol: BrowserWindowState.ownTabsSymbol,
                                        number: 1, isSelected: state.tabs.workspaceID == nil) { state.open(workspace: nil) }
                        ForEach(Array(store.workspaces.enumerated()), id: \.element.id) { index, workspace in
                            WorkspaceButton(name: workspace.name, symbol: workspace.symbol, number: index + 2,
                                            isSelected: state.tabs.workspaceID == workspace.id) { state.open(workspace: workspace.id) }
                                .contextMenu {
                                    Button("Edit Workspace…") { state.workspaceDraft = WorkspaceDraft(workspace) }
                                    Divider()
                                    Button("Delete Workspace…") { state.confirmDelete(workspace) }
                                }
                        }
                    }
                }
                .scrollIndicators(.never)
                .scrollBounceBehavior(.basedOnSize, axes: .horizontal)

                PanelIconButton(systemName: "plus", help: "New Workspace") { state.workspaceDraft = WorkspaceDraft() }
            }
            .frame(height: 30)
        }
    }
}

private struct WorkspaceButton: View {
    let name: String
    let symbol: String
    let number: Int
    let isSelected: Bool
    let action: () -> Void

    @State private var isHovering = false

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(isSelected ? AnyShapeStyle(.tint) : AnyShapeStyle(.secondary))
                .frame(width: 32, height: 28)
                .background {
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .fill(Color.primary.opacity(isSelected ? 0.11 : isHovering ? 0.06 : 0))
                }
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { isHovering = $0 }
        .help(number < 10 ? "\(name) (⌃\(number))" : name)
        .accessibilityLabel(name)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

/// A workspace being made or edited.
struct WorkspaceDraft: Identifiable {
    let id = UUID()
    /// The workspace to change, or nil for a new one.
    var workspaceID: Workspace.ID?
    var name = ""
    var symbol = Workspace.symbols[0]
    /// Whether the tabs on screen move into the new workspace.
    var movesTabs = false

    @MainActor init() {
        // An icon that isn't taken yet, so workspaces look different without any effort.
        let taken = Set(WorkspaceStore.shared.workspaces.map(\.symbol))
        symbol = Workspace.symbols.first { !taken.contains($0) } ?? Workspace.symbols[0]
    }

    init(_ workspace: Workspace) {
        (workspaceID, name, symbol) = (workspace.id, workspace.name, workspace.symbol)
    }
}

/// The sheet for a workspace's name and icon.
struct WorkspaceEditor: View {
    @State var draft: WorkspaceDraft
    let onSave: (WorkspaceDraft) -> Void

    @Environment(\.dismiss) private var dismiss
    @FocusState private var nameFocused: Bool

    private var isNew: Bool { draft.workspaceID == nil }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text(isNew ? "New Workspace" : "Edit Workspace").font(.headline)

            TextField("Name", text: $draft.name, prompt: Text("Work, Travel, Reading…"))
                .textFieldStyle(.roundedBorder)
                .focused($nameFocused)
                .onSubmit(save)

            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 6), count: 6), spacing: 6) {
                ForEach(Workspace.symbols, id: \.self) { symbol in
                    let isSelected = symbol == draft.symbol
                    Button { draft.symbol = symbol } label: {
                        Image(systemName: symbol)
                            .font(.system(size: 15, weight: .medium))
                            .foregroundStyle(isSelected ? AnyShapeStyle(.tint) : AnyShapeStyle(.secondary))
                            .frame(maxWidth: .infinity)
                            .frame(height: 36)
                            .background {
                                RoundedRectangle(cornerRadius: 9, style: .continuous)
                                    .fill(isSelected ? Color.accentColor.opacity(0.16) : Color.primary.opacity(0.05))
                            }
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(symbol.replacingOccurrences(of: ".", with: " "))
                    .accessibilityAddTraits(isSelected ? .isSelected : [])
                }
            }

            if isNew { Toggle("Move this window's current tabs into it", isOn: $draft.movesTabs) }

            HStack {
                Spacer()
                Button("Cancel", role: .cancel) { dismiss() }.keyboardShortcut(.cancelAction)
                Button(isNew ? "Create" : "Save", action: save).keyboardShortcut(.defaultAction)
                    .disabled(draft.name.trimmingCharacters(in: .whitespaces).isEmpty)
            }
        }
        .padding(20)
        .frame(width: 360)
        .onAppear { nameFocused = true }
    }

    private func save() {
        guard !draft.name.trimmingCharacters(in: .whitespaces).isEmpty else { return }
        dismiss()
        onSave(draft)
    }
}
