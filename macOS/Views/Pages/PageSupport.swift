import AppKit
import SwiftUI

extension String {
    /// Shortens to at most `limit` characters, ending in "…" when cut.
    func truncated(to limit: Int) -> String {
        guard count > limit else { return self }
        return String(prefix(limit - 1)).trimmingCharacters(in: .whitespaces) + "…"
    }
}

extension FaviconStore {
    /// A site's saved icon as an image of the given size, for menus and lists.
    func image(for url: URL?, size: CGFloat = 16) -> NSImage? {
        guard let data = iconData(for: url), let source = NSImage(data: data) else { return nil }
        let image = NSImage(size: NSSize(width: size, height: size), flipped: false) { rect in
            source.draw(in: rect, from: .zero, operation: .sourceOver, fraction: 1)
            return true
        }
        return image
    }

    /// A menu-ready icon: the site's own, or a plain globe.
    func menuImage(for url: URL?) -> NSImage {
        if let image = image(for: url) { return image }
        let globe = NSImage(systemSymbolName: "globe", accessibilityDescription: nil) ?? NSImage()
        return globe
    }
}

/// A site's icon, or a globe while none is saved.
struct FaviconView: View {
    let url: URL?
    var size: CGFloat = 16
    @ObservedObject private var store = FaviconStore.shared

    var body: some View {
        if let image = store.image(for: url, size: size) {
            Image(nsImage: image)
                .resizable()
                .interpolation(.high)
                .frame(width: size, height: size)
                .clipShape(RoundedRectangle(cornerRadius: size * 0.2, style: .continuous))
        } else {
            Image(systemName: "globe")
                .font(.system(size: size * 0.75, weight: .medium))
                .foregroundStyle(.secondary)
                .frame(width: size, height: size)
        }
    }
}

/// The frame shared by Capri's own pages: a large title, a row of controls and the content,
/// in a centered column on the window background.
struct InternalPageScaffold<Controls: View, Content: View>: View {
    let title: String
    let symbolName: String
    @ViewBuilder var controls: Controls
    @ViewBuilder var content: Content

    var body: some View {
        VStack(spacing: 0) {
            HStack(alignment: .firstTextBaseline, spacing: 12) {
                Label(title, systemImage: symbolName)
                    .font(.system(size: 28, weight: .semibold))
                    .labelStyle(.titleOnly)
                Spacer()
                controls
            }
            .frame(maxWidth: 820)
            .padding(.horizontal, 32)
            .padding(.top, 44)
            .padding(.bottom, 16)

            Divider().opacity(0.6)

            content
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .background(Color(nsColor: .textBackgroundColor))
    }
}

/// A rounded search field for Capri's pages.
struct PageSearchField: View {
    let prompt: String
    @Binding var text: String

    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: "magnifyingglass")
                .foregroundStyle(.secondary)
            TextField(prompt, text: $text)
                .textFieldStyle(.plain)
            if !text.isEmpty {
                Button {
                    text = ""
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .foregroundStyle(.tertiary)
                }
                .buttonStyle(.plain)
                .help("Clear Search")
            }
        }
        .font(.system(size: 13))
        .padding(.horizontal, 10)
        .frame(width: 240, height: 28)
        .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Color.primary.opacity(0.06)))
    }
}
