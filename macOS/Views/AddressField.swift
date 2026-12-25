import SwiftUI

/// The address field. Shows a short form of the URL at rest and the full URL while editing.
struct AddressField: View {
    @ObservedObject var tab: BrowserTab
    var isFocused: FocusState<Bool>.Binding
    var onCommit: () -> Void
    /// Called by the star button to add or edit the page's bookmark.
    var onBookmark: () -> Void = {}

    @ObservedObject private var bookmarks = BookmarkStore.shared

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
        }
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
        let input = text
        isFocused.wrappedValue = false
        tab.load(userInput: input)
        onCommit()
    }

    private func cancel() {
        text = restingText
        isFocused.wrappedValue = false
        onCommit()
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
