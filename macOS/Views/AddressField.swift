import SwiftUI

/// The address field. Shows a short form of the URL at rest and the full URL while editing.
struct AddressField: View {
    @ObservedObject var tab: BrowserTab
    var isFocused: FocusState<Bool>.Binding
    let suggester: AddressSuggester
    /// Opens a suggestion, or the typed text when there is none.
    var onOpen: (_ suggestion: AddressSuggestion?, _ text: String) -> Void
    /// Called when the user stops editing without opening anything.
    var onCancel: () -> Void
    /// Called when the user starts editing, to gather what can be suggested.
    var onBeginEditing: () -> Void
    /// Called by the star button to add or edit the page's bookmark.
    var onBookmark: () -> Void = {}

    @ObservedObject private var bookmarks = BookmarkStore.shared
    @ObservedObject private var settings = SettingsStore.shared

    @State private var text = ""

    private var restingText: String {
        if let page = tab.internalPage { return page.title }
        return AddressResolver.displayString(for: tab.displayURL)
    }

    private var editingText: String {
        if let page = tab.internalPage { return page.address }
        return tab.displayURL?.absoluteString ?? ""
    }

    var body: some View {
        HStack(spacing: 7) {
            if showsSiteInfo {
                Button {
                    showingSiteInfo.toggle()
                } label: {
                    Image(systemName: leadingSymbol)
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(symbolStyle)
                        .frame(width: 14, height: 16)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help("Connection and website settings")
            } else {
                Image(systemName: leadingSymbol)
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(.secondary)
                    .frame(width: 14)
            }

            TextField("Search or enter address", text: $text)
                .textFieldStyle(.plain)
                .font(.system(size: 13))
                .focused(isFocused)
                .onSubmit(commit)
                .onExitCommand(perform: cancel)
                .onKeyPress(.downArrow) { moveSelection(1) }
                .onKeyPress(.upArrow) { moveSelection(-1) }
                .onKeyPress(keys: [.tab]) { moveSelection($0.modifiers.contains(.shift) ? -1 : 1) }

            if tab.zoom != 1 && !isFocused.wrappedValue && tab.canZoom {
                Button { tab.resetZoom() } label: {
                    Text(PageZoom.label(tab.zoom))
                        .font(.system(size: 10, weight: .medium).monospacedDigit())
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 5)
                        .frame(height: 16)
                        .background(Capsule().fill(Color.primary.opacity(0.08)))
                }
                .buttonStyle(.plain)
                .help("Reset Zoom (⌘0)")
                .transition(.opacity)
            }

            if !isFocused.wrappedValue && tab.isShowingWebPage { ReaderButton(tab: tab, reader: tab.reader) }

            if isBlockingPaused {
                Button { showingSiteInfo = true } label: {
                    Image(systemName: "shield.slash")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(.secondary)
                        .frame(width: 16, height: 18)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help("Blocking is paused on this website")
            }

            if tab.isUsingCamera || tab.isUsingMicrophone {
                Button {
                    tab.stopCapture()
                } label: {
                    Image(systemName: tab.isUsingCamera ? "video.fill" : "mic.fill")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(.white)
                        .frame(width: 20, height: 16)
                        .background(Capsule().fill(tab.isUsingCamera ? Color.green : Color.orange))
                }
                .buttonStyle(.plain)
                .help(tab.isUsingCamera ? "This page is using your camera. Click to stop."
                                        : "This page is using your microphone. Click to stop.")
            }

            if showsStar {
                let isBookmarked = bookmarks.isBookmarked(tab.url)
                Button(action: onBookmark) {
                    Image(systemName: isBookmarked ? "star.fill" : "star")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(isBookmarked ? AnyShapeStyle(.yellow) : AnyShapeStyle(.secondary))
                        .frame(width: 18, height: 18)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help(isBookmarked ? "Edit Bookmark (⌘D)" : "Add Bookmark (⌘D)")
            }
        }
        .padding(.horizontal, 10)
        .frame(height: 32)
        .glassChip(cornerRadius: 10, emphasis: isFocused.wrappedValue ? 1.4 : 1)
        .overlay {
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(Color.accentColor.opacity(isFocused.wrappedValue ? 0.6 : 0), lineWidth: 1)
        }
        .overlay(alignment: .bottom) {
            LoadingBar(progress: tab.estimatedProgress, isLoading: tab.isLoading)
                .padding(.horizontal, 6)
        }
        // Anchored to the whole field, so the popover opens under it inside the panel.
        .popover(isPresented: $showingSiteInfo, arrowEdge: .bottom) {
            SiteInfoPopover(tab: tab)
        }
        .onAppear { text = isFocused.wrappedValue ? editingText : restingText }
        .onChange(of: tab.url) { _, _ in
            if !isFocused.wrappedValue { text = restingText }
        }
        .onChange(of: tab.loadError) { _, _ in
            if !isFocused.wrappedValue { text = restingText }
        }
        .onChange(of: tab.internalPage) { _, _ in
            if !isFocused.wrappedValue { text = restingText }
        }
        .onChange(of: isFocused.wrappedValue) { _, focused in
            text = focused ? editingText : restingText
            if focused { onBeginEditing() } else { suggester.end() }
        }
        .onChange(of: text) { _, text in
            // Only what the user types; the page's own address needs no suggestions.
            if isFocused.wrappedValue { suggester.update(text == editingText ? "" : text) }
        }
        .animation(.easeOut(duration: 0.15), value: tab.zoom)
    }

    private var showsStar: Bool {
        guard !isFocused.wrappedValue, tab.internalPage == nil, let url = tab.url else { return false }
        return url.scheme == "http" || url.scheme == "https"
    }

    @State private var showingSiteInfo = false

    private var symbolStyle: AnyShapeStyle {
        if tab.loadError?.isCertificateProblem == true { return AnyShapeStyle(.red) }
        // Before the first page connects there is nothing to warn about yet.
        guard let scheme = tab.committedURL?.scheme else { return AnyShapeStyle(.secondary) }
        return scheme == "https" ? AnyShapeStyle(.secondary) : AnyShapeStyle(.orange)
    }

    /// Whether the user turned blocking off for this site only.
    private var isBlockingPaused: Bool {
        guard showsSiteInfo, let host = tab.url?.host else { return false }
        let values = settings.values
        return (values.blockTrackers || values.blockAds) && !values.blocksContent(on: host)
    }

    private var showsSiteInfo: Bool {
        guard !isFocused.wrappedValue, tab.internalPage == nil, tab.loadError == nil,
              tab.committedURL != nil, let url = tab.url else { return false }
        return url.scheme == "http" || url.scheme == "https"
    }

    private var leadingSymbol: String {
        if isFocused.wrappedValue { return "magnifyingglass" }
        if let page = tab.internalPage { return page.symbolName }
        if tab.loadError?.isCertificateProblem == true { return "lock.slash.fill" }
        if tab.url == nil { return "magnifyingglass" }
        if tab.committedURL == nil { return "globe" }
        if tab.committedURL?.scheme != "https" { return "exclamationmark.triangle.fill" }
        return tab.hasOnlySecureContent ? "lock.fill" : "lock.open.fill"
    }

    private func commit() {
        onOpen(suggester.selected, text)
    }

    private func moveSelection(_ offset: Int) -> KeyPress.Result {
        guard suggester.isActive else { return .ignored }
        suggester.moveSelection(by: offset)
        return .handled
    }

    private func cancel() {
        text = restingText
        isFocused.wrappedValue = false
        onCancel()
    }
}

/// Opens and closes Reader Mode, on pages that have an article.
private struct ReaderButton: View {
    let tab: BrowserTab
    @ObservedObject var reader: ReaderMode

    var body: some View {
        if reader.isAvailable || reader.isActive {
            Button { Task { _ = await tab.toggleReader() } } label: {
                Image(systemName: "doc.plaintext")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(reader.isActive ? AnyShapeStyle(.tint) : AnyShapeStyle(.secondary))
                    .frame(width: 16, height: 18)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help(reader.isActive ? "Close Reader Mode (⇧⌘R)" : "Open Reader Mode (⇧⌘R)")
        }
    }
}

/// A hairline progress indicator along the bottom of the address field.
private struct LoadingBar: View {
    let progress: Double
    let isLoading: Bool

    var body: some View {
        GeometryReader { proxy in
            Capsule()
                .fill(.tint)
                .frame(width: proxy.size.width * max(0.05, progress), height: 2)
                .opacity(isLoading ? 1 : 0)
                .animation(.easeOut(duration: 0.2), value: progress)
                .animation(.easeOut(duration: 0.3), value: isLoading)
        }
        .frame(height: 2)
    }
}
