import AppKit
import SwiftUI

/// One tab in the side panel's list.
struct TabRow: View {
    @ObservedObject var tab: BrowserTab
    let isSelected: Bool
    let onSelect: () -> Void
    let onClose: () -> Void

    @State private var isHovering = false

    var body: some View {
        HStack(spacing: 8) {
            Favicon(tab: tab)
                .frame(width: 16, height: 16)

            Text(tab.displayTitle)
                .font(.system(size: 13))
                .lineLimit(1)
                .truncationMode(.tail)
                .foregroundStyle(isSelected ? Color.primary : Color.secondary)

            Spacer(minLength: 0)

            if !tab.dialogs.isEmpty && !isSelected {
                Image(systemName: "exclamationmark.bubble.fill")
                    .font(.system(size: 11))
                    .foregroundStyle(.tint)
                    .help("This page is waiting for an answer")
            }

            if isHovering {
                Button(action: onClose) {
                    Image(systemName: "xmark")
                        .font(.system(size: 9, weight: .bold))
                        .frame(width: 18, height: 18)
                        .foregroundStyle(.secondary)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help("Close Tab")
            }
        }
        .padding(.horizontal, 8)
        .frame(height: 32)
        .background {
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(Color.primary.opacity(isSelected ? 0.11 : (isHovering ? 0.05 : 0)))
        }
        .contentShape(Rectangle())
        .onTapGesture(perform: onSelect)
        .onHover { isHovering = $0 }
        .contextMenu {
            Button("Close Tab", action: onClose)
            if let url = tab.url {
                Button("Copy Link") {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(url.absoluteString, forType: .string)
                }
            }
        }
        .animation(.easeOut(duration: 0.12), value: isHovering)
    }
}

/// The page's icon, a spinner while a page without one loads, or a globe as a fallback.
private struct Favicon: View {
    @ObservedObject var tab: BrowserTab

    var body: some View {
        if tab.internalPage == nil, let image = tab.iconData.flatMap(NSImage.init(data:)) {
            Image(nsImage: image)
                .resizable().interpolation(.high).aspectRatio(contentMode: .fit)
                .clipShape(RoundedRectangle(cornerRadius: 3, style: .continuous))
        } else {
            placeholder
        }
    }

    @ViewBuilder
    private var placeholder: some View {
        if let page = tab.internalPage {
            Image(systemName: page.symbolName)
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(.secondary)
        } else if tab.isLoading {
            ProgressView().controlSize(.mini)
        } else {
            Image(systemName: tab.url == nil ? "sparkle" : "globe")
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(.secondary)
        }
    }
}
