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
    /// How long the panel stays when it shows itself, such as when a download starts.
    static let peekDuration: TimeInterval = 2.5
    /// The slide in and out.
    static let animation: Animation = .spring(response: slideResponse, dampingFraction: slideDamping)
    static let slideResponse = 0.38, slideDamping = 0.82

    // MARK: State

    /// Docked: the panel stays open and the page makes room for it.
    @Published private(set) var isPinned = false

    /// Opened by the pointer reaching the edge.
    @Published private(set) var isHoverRevealed = false

    /// Held open while the user types in the address field.
    @Published private(set) var isEditingAddress = false

    /// Held open while the current tab has nothing loaded.
    @Published private(set) var isShowingBlankTab = false

    var isVisible: Bool {
        isPinned || isHoverRevealed || isEditingAddress || isShowingBlankTab
    }

    private var hideTask: Task<Void, Never>?
    private var isPointerNearPanel = false

    // MARK: Input

    /// Feed every pointer position, in window coordinates measured from the leading edge.
    func pointerMoved(to point: CGPoint, panelWidth: CGFloat) {
        isPointerNearPanel = point.x <= panelWidth + Self.hideMargin
        if point.x <= Self.activationEdgeWidth {
            reveal()
        } else if point.x > panelWidth + Self.hideMargin {
            scheduleHide()
        } else if isVisible {
            // Over the panel or its margin: keep it open, even after whatever else
            // was holding it open (editing, a blank tab, pinning) lets go.
            cancelHide()
            setHoverRevealed(true)
        }
    }

    /// The pointer left the window entirely.
    func pointerExitedWindow() {
        isPointerNearPanel = false
        scheduleHide()
    }

    /// Opens the panel from a keyboard shortcut or menu item.
    func reveal() {
        cancelHide()
        setHoverRevealed(true)
    }

    /// Shows the panel for a moment, unless the pointer goes to it.
    func peek() {
        guard !isVisible else { return }
        reveal()
        scheduleHide(after: Self.peekDuration)
    }

    func togglePinned() {
        withAnimation(Self.animation) { isPinned.toggle() }
    }

    func setEditingAddress(_ editing: Bool) {
        guard editing != isEditingAddress else { return }
        withAnimation(Self.animation) { isEditingAddress = editing }
        // A panel opened from the keyboard has no pointer over it whose leaving would hide it.
        if !editing && !isPointerNearPanel { scheduleHide() }
    }

    func setShowingBlankTab(_ blank: Bool) {
        guard blank != isShowingBlankTab else { return }
        withAnimation(Self.animation) { isShowingBlankTab = blank }
    }

    // MARK: Private

    private func scheduleHide(after delay: TimeInterval? = nil) {
        guard isHoverRevealed, hideTask == nil else { return }
        hideTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(delay ?? Self.hideDelay))
            guard !Task.isCancelled, let self else { return }
            self.hideTask = nil
            self.setHoverRevealed(false)
        }
    }

    /// Every visibility change goes through `withAnimation`, so the panel always slides.
    private func setHoverRevealed(_ revealed: Bool) {
        guard revealed != isHoverRevealed else { return }
        withAnimation(Self.animation) { isHoverRevealed = revealed }
    }

    private func cancelHide() {
        hideTask?.cancel()
        hideTask = nil
    }
}
