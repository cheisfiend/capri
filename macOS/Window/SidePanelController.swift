import Foundation
import SwiftUI

/// Decides when the floating side panel is on screen.
///
/// The panel slides in when the pointer touches the window's leading edge and slides away
/// once the pointer has moved well clear of it. It also stays open while it is pinned,
/// while the address field is being edited, and while the current tab is blank.
@MainActor
final class SidePanelController: ObservableObject {

    // MARK: Tuning

    /// Width of the invisible strip along the leading edge that reveals the panel.
    static let activationEdgeWidth: CGFloat = 10
    /// How far past the panel's trailing edge the pointer may wander before the panel hides.
    static let hideMargin: CGFloat = 36
    /// Pause before hiding, so a brief overshoot does not dismiss the panel.
    static let hideDelay: TimeInterval = 0.4

    // MARK: State

    /// Docked: the panel stays open and the page makes room for it.
    @Published var isPinned = false

    /// Opened by the pointer reaching the edge.
    @Published private(set) var isHoverRevealed = false

    /// Held open while the user types in the address field.
    @Published var isEditingAddress = false

    /// Held open while the current tab has nothing loaded.
    @Published var isShowingBlankTab = false

    var isVisible: Bool {
        isPinned || isHoverRevealed || isEditingAddress || isShowingBlankTab
    }

    private var hideTask: Task<Void, Never>?

    // MARK: Input

    /// Feed every pointer position, in window coordinates measured from the leading edge.
    func pointerMoved(to point: CGPoint, panelWidth: CGFloat) {
        if point.x <= Self.activationEdgeWidth {
            reveal()
        } else if point.x > panelWidth + Self.hideMargin {
            scheduleHide()
        } else if isVisible {
            // Over the panel or its margin: keep it open, even after whatever else
            // was holding it open (editing, a blank tab, pinning) lets go.
            cancelHide()
            if !isHoverRevealed { isHoverRevealed = true }
        }
    }

    /// The pointer left the window entirely.
    func pointerExitedWindow() {
        scheduleHide()
    }

    /// Opens the panel from a keyboard shortcut or menu item.
    func reveal() {
        cancelHide()
        if !isHoverRevealed { isHoverRevealed = true }
    }

    func hideNow() {
        cancelHide()
        isHoverRevealed = false
    }

    func togglePinned() {
        isPinned.toggle()
    }

    // MARK: Private

    private func scheduleHide() {
        guard isHoverRevealed, hideTask == nil else { return }
        hideTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(Self.hideDelay))
            guard !Task.isCancelled, let self else { return }
            self.hideTask = nil
            self.isHoverRevealed = false
        }
    }

    private func cancelHide() {
        hideTask?.cancel()
        hideTask = nil
    }
}
