import SwiftUI

/// Back, forward, the address and the tabs, under the page on a narrow screen.
struct BottomBar: View {
    @ObservedObject var model: BrowserModel
    @ObservedObject var tab: BrowserTab
    @ObservedObject var reader: ReaderMode

    var body: some View {
        HStack(spacing: 4) {
            BackForwardButtons(tab: tab)
            AddressButton(model: model, tab: tab)
            PageMenu(model: model, tab: tab, reader: reader)
            Button { model.sheet = .tabs } label: {
                Image(systemName: "square.on.square").barButton()
            }
            .accessibilityLabel("Tabs")
            .accessibilityValue("\(model.tabs.tabs.count)")
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 6)
        .glassSurface(cornerRadius: 26)
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
    }
}

struct BackForwardButtons: View {
    @ObservedObject var tab: BrowserTab

    var body: some View {
        Button { tab.goBack() } label: { Image(systemName: "chevron.left").barButton() }
            .disabled(!tab.canGoBackOverall)
            .accessibilityLabel("Back")
        Button { tab.goForward() } label: { Image(systemName: "chevron.right").barButton() }
            .disabled(!tab.canGoForward)
            .accessibilityLabel("Forward")
    }
}

/// Shows where the page is from. Tapping it edits the address.
struct AddressButton: View {
    @ObservedObject var model: BrowserModel
    @ObservedObject var tab: BrowserTab

    var body: some View {
        Button { model.sheet = .address } label: {
            HStack(spacing: 5) {
                if tab.isShowingWebPage {
                    Image(systemName: tab.hasOnlySecureContent ? "lock.fill" : "lock.open")
                        .font(.caption2)
                        .foregroundStyle(tab.hasOnlySecureContent ? AnyShapeStyle(.secondary) : AnyShapeStyle(.orange))
                        .accessibilityLabel(tab.hasOnlySecureContent ? "Secure" : "Not secure")
                }
                Text(host).lineLimit(1).truncationMode(.head)
            }
            .font(.subheadline)
            .foregroundStyle(tab.displayURL == nil ? .secondary : .primary)
            .frame(maxWidth: .infinity, minHeight: 40)
            .background(.quaternary.opacity(0.6), in: Capsule())
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityHint("Edits the address")
    }

    private var host: String {
        guard let url = tab.displayURL else { return tab.internalPage?.title ?? "Search or address" }
        return url.host.map(BrowserSettings.siteKey) ?? AddressResolver.displayString(for: url)
    }
}

struct PageMenu: View {
    @ObservedObject var model: BrowserModel
    @ObservedObject var tab: BrowserTab
    @ObservedObject var reader: ReaderMode
    @ObservedObject private var bookmarks = BookmarkStore.shared
    @ObservedObject private var settings = SettingsStore.shared

    var body: some View {
        Menu {
            Section {
                Button { model.toggleReader() } label: {
                    Label(reader.isActive ? "Close Reader" : "Reader", systemImage: "doc.plaintext")
                }
                if reader.isActive {
                    Picker("Reader Theme", selection: $settings.values.readerStyle.theme) {
                        ForEach(ReaderStyle.Theme.allCases) { Text($0.title).tag($0) }
                    }
                    .pickerStyle(.menu)
                }
                Button { model.findInPage() } label: { Label("Find in Page", systemImage: "text.magnifyingglass") }
                ControlGroup {
                    Button { tab.zoomOut() } label: { Label("Smaller", systemImage: "minus.magnifyingglass") }.disabled(!tab.canZoomOut)
                    Button { tab.resetZoom() } label: { Text(tab.zoom, format: .percent.precision(.fractionLength(0))) }.disabled(!tab.canResetZoom)
                    Button { tab.zoomIn() } label: { Label("Larger", systemImage: "plus.magnifyingglass") }.disabled(!tab.canZoomIn)
                }
            }
            Section {
                Button { model.toggleBookmark() } label: {
                    bookmarks.isBookmarked(tab.url)
                        ? Label("Remove Bookmark", systemImage: "star.slash") : Label("Add Bookmark", systemImage: "star")
                }
                if let url = tab.url { ShareLink(item: url) }
                Button { tab.reloadOrStop() } label: {
                    tab.isLoading ? Label("Stop", systemImage: "xmark") : Label("Reload", systemImage: "arrow.clockwise")
                }
            }
        } label: {
            Image(systemName: "ellipsis").barButton()
        }
        .disabled(!tab.isShowingWebPage)
        .accessibilityLabel("Page Menu")
    }
}

extension Image {
    /// Big enough to tap.
    func barButton() -> some View {
        font(.system(size: 17, weight: .medium)).frame(width: 40, height: 44).contentShape(Rectangle())
    }
}

/// The side panel on a wide screen: the address and buttons over the list of tabs.
struct SidePanelContent: View {
    @ObservedObject var model: BrowserModel

    var body: some View {
        PanelList(model: model)
            .scrollContentBackground(.hidden)
            .safeAreaInset(edge: .top) {
                VStack(spacing: 6) {
                    HStack {
                        Button { withAnimation(.snappy) { model.isPanelOpen = false } } label: {
                            Image(systemName: "sidebar.left").barButton()
                        }
                        .accessibilityLabel("Hide Side Panel")
                        Spacer()
                        if let tab = model.selectedTab {
                            BackForwardButtons(tab: tab).id(tab.id)
                            PageMenu(model: model, tab: tab, reader: tab.reader).id(tab.id)
                        }
                    }
                    if let tab = model.selectedTab { AddressButton(model: model, tab: tab).id(tab.id) }
                }
                .padding(.horizontal, 12)
                .padding(.top, 8)
            }
            .containerBackgroundIfAvailable()
    }
}

private extension View {
    /// Lets the panel's glass show through the navigation stack.
    @ViewBuilder func containerBackgroundIfAvailable() -> some View {
        if #available(iOS 18.0, *) { containerBackground(.clear, for: .navigation) } else { self }
    }
}
