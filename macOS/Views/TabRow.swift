import AppKit
import SwiftUI
import UniformTypeIdentifiers

/// One tab in the side panel's list.
struct TabRow: View {
    @ObservedObject var tab: BrowserTab
    let isSelected: Bool
    let state: BrowserWindowState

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

            if state.tabs.split?.contains(tab.id) == true {
                Image(systemName: "rectangle.split.2x1")
                    .font(.system(size: 10, weight: .medium))
                    .foregroundStyle(.tertiary)
                    .accessibilityLabel("In Split View")
            }

            if !tab.dialogs.isEmpty && !isSelected {
                Image(systemName: "exclamationmark.bubble.fill")
                    .font(.system(size: 11))
                    .foregroundStyle(.tint)
                    .help("This page is waiting for an answer")
            }

            CaptureBadge(tab: tab)
            SoundButton(tab: tab)

            if isHovering {
                Button { state.close(tab) } label: {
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
        .onTapGesture { state.tabs.select(tab) }
        .onHover { isHovering = $0 }
        .contextMenu { TabMenu(tab: tab, state: state) }
        .modifier(TabAccessibility(tab: tab, isSelected: isSelected, state: state))
        .animation(.easeOut(duration: 0.12), value: isHovering)
    }
}

/// Makes a tab one element for VoiceOver, with what its small buttons do as actions, and lets
/// keyboard navigation reach it: Space or Return selects it, Delete closes it.
private struct TabAccessibility: ViewModifier {
    @ObservedObject var tab: BrowserTab
    let isSelected: Bool
    let state: BrowserWindowState

    private var status: String {
        var parts: [String] = []
        if tab.isPinned { parts.append("pinned") }
        if state.tabs.split?.contains(tab.id) == true { parts.append("in Split View") }
        if !tab.dialogs.isEmpty && !isSelected { parts.append("waiting for an answer") }
        if tab.isUsingCamera { parts.append("using your camera") }
        if tab.isUsingMicrophone { parts.append("using your microphone") }
        if tab.isMuted { parts.append("muted") } else if tab.isPlayingAudio { parts.append("playing sound") }
        if tab.isLoading { parts.append("loading") }
        return parts.joined(separator: ", ")
    }

    func body(content: Content) -> some View {
        content
            .contentShape(.focusEffect, RoundedRectangle(cornerRadius: 10, style: .continuous))
            .focusable(interactions: .activate)
            .onKeyPress(keys: [.space, .return]) { _ in
                state.tabs.select(tab)
                return .handled
            }
            .onKeyPress(keys: [.delete, .deleteForward]) { _ in
                state.close(tab)
                return .handled
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(tab.displayTitle)
            .accessibilityValue(status)
            .accessibilityAddTraits(isSelected ? [.isButton, .isSelected] : .isButton)
            .accessibilityAction { state.tabs.select(tab) }
            .accessibilityActions {
                Button("Close Tab") { state.close(tab) }
                if tab.canMute, tab.isPlayingAudio || tab.isMuted {
                    Button(tab.isMuted ? "Unmute Tab" : "Mute Tab") { tab.toggleMuted() }
                }
                if tab.isUsingCamera || tab.isUsingMicrophone {
                    Button("Stop Camera and Microphone") { tab.stopCapture() }
                }
            }
    }
}

/// A pinned tab: just its icon, in the grid at the top of the side panel.
struct PinnedTab: View {
    @ObservedObject var tab: BrowserTab
    let isSelected: Bool
    let state: BrowserWindowState

    @State private var isHovering = false

    var body: some View {
        Favicon(tab: tab)
            .frame(width: 18, height: 18)
            .frame(maxWidth: .infinity)
            .frame(height: 38)
            .background {
                RoundedRectangle(cornerRadius: 11, style: .continuous)
                    .fill(Color.primary.opacity(isSelected ? 0.14 : (isHovering ? 0.09 : 0.05)))
            }
            .overlay(alignment: .topTrailing) { SoundButton(tab: tab) }
            .overlay(alignment: .topLeading) { CaptureBadge(tab: tab).padding(2) }
            .contentShape(Rectangle())
            .onTapGesture { state.tabs.select(tab) }
            .onHover { isHovering = $0 }
            .help(tab.displayTitle)
            .contextMenu { TabMenu(tab: tab, state: state) }
            .modifier(TabAccessibility(tab: tab, isSelected: isSelected, state: state))
    }
}

/// Shows that a page is using the camera or microphone. Clicking it stops that.
struct CaptureBadge: View {
    @ObservedObject var tab: BrowserTab

    var body: some View {
        if tab.isUsingCamera || tab.isUsingMicrophone {
            let device = tab.isUsingCamera ? "camera" : "microphone"
            Button { tab.stopCapture() } label: {
                Image(systemName: tab.isUsingCamera ? "video.fill" : "mic.fill")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(.white)
                    .frame(width: 20, height: 16)
                    .background(Capsule().fill(tab.isUsingCamera ? Color.green : Color.orange))
            }
            .buttonStyle(.plain)
            .help("This page is using your \(device). Click to stop.")
            .accessibilityLabel("Using your \(device)")
            .accessibilityHint("Stops it")
        }
    }
}

/// Shows that a tab is playing sound or muted. Clicking it mutes or unmutes the tab.
private struct SoundButton: View {
    @ObservedObject var tab: BrowserTab

    var body: some View {
        if tab.isPlayingAudio || tab.isMuted {
            Button { tab.toggleMuted() } label: {
                Image(systemName: tab.isMuted ? "speaker.slash.fill" : "speaker.wave.2.fill")
                    .font(.system(size: 10, weight: .medium))
                    .foregroundStyle(.secondary)
                    .frame(width: 18, height: 18)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help(tab.isMuted ? "Unmute Tab" : "Mute Tab")
        }
    }
}

private struct TabMenu: View {
    @ObservedObject var tab: BrowserTab
    let state: BrowserWindowState

    var body: some View {
        Button(tab.isPinned ? "Unpin Tab" : "Pin Tab") { state.tabs.setPinned(!tab.isPinned, tab) }
        if tab.canMute {
            Button(tab.isMuted ? "Unmute Tab" : "Mute Tab") { tab.toggleMuted() }
        }
        if let url = tab.url {
            Button("Copy Link") { NSPasteboard.general.copy(url) }
        }
        Divider()
        if state.tabs.split?.contains(tab.id) == true {
            Button("Close Split View") { state.tabs.closeSplit() }
        } else {
            Button("Open in Split View") { state.tabs.openSplit(with: tab) }
                .disabled(tab.id == state.tabs.selectedTabID)
        }
        if !state.isPrivate, !WorkspaceStore.shared.workspaces.isEmpty {
            Menu("Move to Workspace") {
                if state.tabs.workspaceID != nil {
                    Button(BrowserWindowState.ownTabsName) { state.tabs.move(tab, toWorkspace: nil) }
                }
                ForEach(WorkspaceStore.shared.workspaces.filter { $0.id != state.tabs.workspaceID }) { workspace in
                    Button(workspace.name) { state.tabs.move(tab, toWorkspace: workspace.id) }
                }
            }
        }
        Divider()
        Button("Close Tab") { state.close(tab) }
    }
}

extension NSPasteboard {
    func copy(_ url: URL) {
        clearContents()
        setString(url.absoluteString, forType: .string)
    }
}

// MARK: - Dragging

extension UTType {
    /// A tab being dragged within Capri.
    static let capriTab = UTType(exportedAs: "com.cheisfiend.capri.tab")
}

/// Lets a tab be dragged to a new place. The others make room while it moves.
struct TabDragging: ViewModifier {
    let tab: BrowserTab
    let tabs: TabStore
    @Binding var dragged: BrowserTab?

    func body(content: Content) -> some View {
        content
            .onDrag {
                dragged = tab
                // Other apps get the page's address.
                let item = tab.url.map { NSItemProvider(object: $0 as NSURL) } ?? NSItemProvider()
                item.registerDataRepresentation(forTypeIdentifier: UTType.capriTab.identifier, visibility: .ownProcess) {
                    $0(Data(), nil)
                    return nil
                }
                return item
            }
            .onDrop(of: [.capriTab], delegate: TabDrop(target: tab, tabs: tabs, dragged: $dragged))
    }
}

/// Moves the dragged tab as it passes over the others. Without a target, it goes to the end.
struct TabDrop: DropDelegate {
    let target: BrowserTab?
    let tabs: TabStore
    @Binding var dragged: BrowserTab?

    /// Tabs belong to their window, so one dragged from another window is left where it is.
    func validateDrop(info: DropInfo) -> Bool {
        dragged.map { tab in tabs.tabs.contains { $0 === tab } } ?? false
    }

    func dropEntered(info: DropInfo) {
        guard let dragged else { return }
        if let target { tabs.move(dragged, to: target) } else { tabs.moveToEnd(dragged) }
    }

    func dropUpdated(info: DropInfo) -> DropProposal? { DropProposal(operation: .move) }

    func performDrop(info: DropInfo) -> Bool {
        dragged = nil
        return true
    }
}

// MARK: - Icon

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
            Image(systemName: tab.displayURL == nil ? "sparkle" : "globe")
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(.secondary)
        }
    }
}
