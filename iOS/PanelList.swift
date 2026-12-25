import SwiftUI

/// Tabs, workspaces and downloads, and the way to everything else. The side panel shows it on a
/// wide screen, a sheet on a narrow one.
struct PanelList: View {
    @ObservedObject var model: BrowserModel
    @ObservedObject private var workspaces = WorkspaceStore.shared

    var body: some View {
        List {
            if !model.tabs.pinnedTabs.isEmpty {
                Section("Pinned") { rows(model.tabs.pinnedTabs) }
            }
            Section(model.isPrivate ? "Private Tabs" : "Tabs") { rows(model.tabs.unpinnedTabs) }
            DownloadRows(downloads: model.tabs.downloads)
        }
        .listStyle(.insetGrouped)
        .navigationTitle(title)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarLeading) { if !model.isPrivate { workspaceMenu } }
            ToolbarItemGroup(placement: .bottomBar) {
                Button { model.sheet = .bookmarks } label: { Label("Bookmarks", systemImage: "book") }
                Spacer()
                Button { model.sheet = .history } label: { Label("History", systemImage: "clock") }
                Spacer()
                Button { model.newTab() } label: { Label("New Tab", systemImage: "plus") }
                Spacer()
                Button { withAnimation { model.isPrivate ? model.leavePrivate() : model.enterPrivate() } } label: {
                    Label(model.isPrivate ? "Leave Private Browsing" : "Browse Privately",
                          systemImage: model.isPrivate ? "hand.raised.fill" : "hand.raised")
                }
                Spacer()
                Button { model.sheet = .settings } label: { Label("Settings", systemImage: "gearshape") }
            }
        }
    }

    private var title: String {
        if model.isPrivate { return "Private" }
        return model.tabs.workspaceID.flatMap { workspaces[$0]?.name } ?? "Capri"
    }

    private func rows(_ tabs: [BrowserTab]) -> some View {
        ForEach(tabs) { tab in
            TabRowView(tab: tab, isSelected: tab.id == model.tabs.selectedTabID, select: { model.select(tab) }, close: { model.close(tab) })
                .swipeActions { Button("Close", role: .destructive) { model.close(tab) } }
                .contextMenu {
                    Button(tab.isPinned ? "Unpin" : "Pin", systemImage: tab.isPinned ? "pin.slash" : "pin") {
                        model.tabs.setPinned(!tab.isPinned, tab)
                    }
                    Button("Close", systemImage: "xmark", role: .destructive) { model.close(tab) }
                }
        }
    }

    private var workspaceMenu: some View {
        Menu {
            Picker("Workspace", selection: Binding(get: { model.tabs.workspaceID }, set: { model.tabs.open(workspace: $0) })) {
                Label("My Tabs", systemImage: "iphone").tag(Workspace.ID?.none)
                ForEach(workspaces.workspaces) { Label($0.name, systemImage: $0.symbol).tag(Workspace.ID?.some($0.id)) }
            }
            Button("New Workspace", systemImage: "plus") {
                model.tabs.newWorkspace(name: "Workspace \(workspaces.workspaces.count + 1)", symbol: Workspace.symbols[0])
            }
        } label: {
            Label("Workspaces", systemImage: "square.stack.3d.up")
        }
    }
}

private struct TabRowView: View {
    @ObservedObject var tab: BrowserTab
    let isSelected: Bool
    let select: () -> Void
    let close: () -> Void

    var body: some View {
        HStack(spacing: 10) {
            Button(action: select) {
                HStack(spacing: 10) {
                    SiteIconView(data: tab.iconData)
                    Text(tab.displayTitle).lineLimit(1).foregroundStyle(.primary)
                    Spacer(minLength: 0)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            Button(action: close) { Image(systemName: "xmark").font(.footnote.weight(.semibold)).frame(width: 32, height: 32) }
                .buttonStyle(.plain)
                .foregroundStyle(.secondary)
                .accessibilityLabel("Close \(tab.displayTitle)")
        }
        .listRowBackground(isSelected ? Color.accentColor.opacity(0.16) : nil)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

struct SiteIconView: View {
    let data: Data?

    var body: some View {
        Group {
            if let image = data.flatMap(UIImage.init(data:)) {
                Image(uiImage: image).resizable().scaledToFit().clipShape(RoundedRectangle(cornerRadius: 4))
            } else {
                Image(systemName: "globe").foregroundStyle(.secondary)
            }
        }
        .frame(width: 20, height: 20)
        .accessibilityHidden(true)
    }
}

private struct DownloadRows: View {
    @ObservedObject var downloads: DownloadManager

    var body: some View {
        if !downloads.items.isEmpty {
            Section("Downloads") {
                ForEach(downloads.items) { item in
                    DownloadRow(item: item).swipeActions { Button("Remove", role: .destructive) { downloads.remove(item) } }
                }
            }
        }
    }
}

private struct DownloadRow: View {
    @ObservedObject var item: DownloadItem

    var body: some View {
        HStack {
            VStack(alignment: .leading, spacing: 3) {
                Text(item.fileName).lineLimit(1).truncationMode(.middle)
                switch item.state {
                case .running: ProgressView(value: item.progress).progressViewStyle(.linear)
                case .finished: Text("Saved in Files › Capri").font(.caption).foregroundStyle(.secondary)
                case .cancelled: Text("Cancelled").font(.caption).foregroundStyle(.secondary)
                case .failed(let message): Text(message).font(.caption).foregroundStyle(.red)
                }
            }
            Spacer()
            if item.state == .finished, let url = item.fileURL { ShareLink(item: url).labelStyle(.iconOnly) }
        }
    }
}
