import AppKit
import SwiftUI

/// The downloads in the side panel, above New Tab. Takes no room when there are none.
struct DownloadsList: View {
    @ObservedObject var downloads: DownloadManager

    var body: some View {
        if !downloads.items.isEmpty {
            VStack(alignment: .leading, spacing: 2) {
                HStack {
                    Text("Downloads")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(.secondary)
                    Spacer()
                    if downloads.runningCount < downloads.items.count {
                        Button("Clear") { downloads.clearFinished() }
                            .buttonStyle(.plain)
                            .font(.system(size: 11))
                            .foregroundStyle(.secondary)
                            .help("Clear the list. The files stay in Downloads.")
                    }
                }
                .padding(.horizontal, 8)

                ScrollView(.vertical) {
                    VStack(spacing: 2) {
                        ForEach(downloads.items) { item in
                            DownloadRow(item: item, downloads: downloads)
                        }
                    }
                }
                .scrollIndicators(.never)
                .frame(height: CGFloat(min(downloads.items.count, 3)) * (DownloadRow.height + 2))
            }
        }
    }
}

private struct DownloadRow: View {
    static let height: CGFloat = 38

    @ObservedObject var item: DownloadItem
    let downloads: DownloadManager
    @State private var isHovering = false

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: symbolName)
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(.secondary)
                .frame(width: 16)

            VStack(alignment: .leading, spacing: 3) {
                Text(item.fileName)
                    .font(.system(size: 12))
                    .lineLimit(1)
                    .truncationMode(.middle)
                if item.isRunning {
                    ProgressView(value: item.progress)
                        .progressViewStyle(.linear)
                        .controlSize(.mini)
                } else {
                    Text(status)
                        .font(.system(size: 10))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }

            Spacer(minLength: 0)

            if item.state == .finished && isHovering {
                iconButton("magnifyingglass", help: "Show in Finder", action: showInFinder)
            }
            if item.isRunning || isHovering {
                iconButton("xmark", help: removeTitle, action: remove)
            }
        }
        .padding(.horizontal, 8)
        .frame(height: Self.height)
        .background {
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(Color.primary.opacity(isHovering ? 0.05 : 0))
        }
        .contentShape(Rectangle())
        .onTapGesture(count: 2, perform: open)
        .onHover { isHovering = $0 }
        .contextMenu {
            if item.state == .finished {
                Button("Open", action: open)
                Button("Show in Finder", action: showInFinder)
            }
            Button(removeTitle, action: remove)
        }
        .help(helpText)
        .contentShape(.focusEffect, RoundedRectangle(cornerRadius: 8, style: .continuous))
        .focusable(interactions: .activate)
        .onKeyPress(keys: [.space, .return]) { _ in
            open()
            return .handled
        }
        .onKeyPress(keys: [.delete, .deleteForward]) { _ in
            remove()
            return .handled
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(item.fileName)
        .accessibilityValue(spokenStatus)
        .accessibilityAddTraits(item.state == .finished ? .isButton : [])
        .accessibilityAction(.default, open)
        .accessibilityActions {
            if item.state == .finished { Button("Show in Finder", action: showInFinder) }
            Button(removeTitle, action: remove)
        }
    }

    private var removeTitle: String { item.isRunning ? "Cancel Download" : "Remove from List" }

    private func remove() {
        if item.isRunning { downloads.cancel(item) } else { downloads.remove(item) }
    }

    private func open() {
        if item.state == .finished, let url = item.fileURL { NSWorkspace.shared.open(url) }
    }

    private var spokenStatus: String {
        switch item.state {
        case .running: item.progress.map { "Downloading, \(Int($0 * 100)) percent" } ?? "Downloading"
        case .failed(let reason): "\(status). \(reason)"
        default: status
        }
    }

    private func iconButton(_ name: String, help: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: name)
                .font(.system(size: 9, weight: .bold))
                .frame(width: 18, height: 18)
                .foregroundStyle(.secondary)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(help)
    }

    private var symbolName: String {
        switch item.state {
        case .running: "arrow.down.circle"
        case .finished: "doc"
        case .cancelled: "slash.circle"
        case .failed: "exclamationmark.circle"
        }
    }

    private var status: String {
        switch item.state {
        case .running: ""
        case .finished: "Saved to Downloads"
        case .cancelled: "Cancelled"
        case .failed: "Couldn't download"
        }
    }

    private var helpText: String {
        if case .failed(let reason) = item.state { return reason }
        return item.fileName
    }

    private func showInFinder() {
        if let url = item.fileURL { NSWorkspace.shared.activateFileViewerSelecting([url]) }
    }
}
