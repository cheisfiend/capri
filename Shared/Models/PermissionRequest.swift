import Foundation

/// A website asking to use the camera, microphone, location or notifications, waiting for
/// the user to answer Capri's prompt.
@MainActor
final class PermissionRequest: Identifiable {
    let id = UUID()
    let origin: SiteOrigin
    /// The site asking, as the prompt names it.
    var host: String { origin.title }
    /// What it asks for. Camera and microphone can be asked for together.
    let kinds: [PermissionKind]
    private var handler: ((Bool) -> Void)?
    private let settings: SettingsStore

    init(origin: SiteOrigin, kinds: [PermissionKind], settings: SettingsStore? = nil, handler: @escaping (Bool) -> Void) {
        self.settings = settings ?? .shared
        self.origin = origin
        self.kinds = kinds
        self.handler = handler
    }

    /// "use your camera and microphone"
    var phrase: String {
        if kinds == [.camera, .microphone] { return "use your camera and microphone" }
        return kinds.map(\.requestPhrase).joined(separator: " and ")
    }

    var symbolName: String {
        kinds.count > 1 ? "video.badge.waveform" : (kinds.first?.symbolName ?? "questionmark")
    }

    /// Answers the request once; later calls do nothing. With `remember`, the answer is saved
    /// for the site and shows in Settings › Websites.
    func answer(_ allowed: Bool, remember: Bool) {
        guard let handler else { return }
        self.handler = nil
        if remember {
            for kind in kinds {
                settings.values.setDecision(allowed ? .allow : .deny, for: kind, origin: origin)
            }
        }
        handler(allowed)
    }

    /// Answers "no" without remembering, for a page that goes away before the user decides.
    func cancel() {
        answer(false, remember: false)
    }
}

/// Decides a site's request from saved settings, or asks the user.
@MainActor
enum PermissionPolicy {
    /// Calls `decide` straight away when the settings already answer every kind;
    /// otherwise returns a request for the prompt.
    static func evaluate(
        origin: SiteOrigin,
        kinds: [PermissionKind],
        isPrivate: Bool,
        settings store: SettingsStore? = nil,
        decide: @escaping (Bool) -> Void
    ) -> PermissionRequest? {
        let settings = (store ?? .shared).values
        let decisions = kinds.map {
            isPrivate ? settings.privateDecision(for: $0) : settings.decision(for: $0, origin: origin)
        }
        if decisions.contains(.deny) {
            decide(false)
            return nil
        }
        if decisions.allSatisfy({ $0 == .allow }) {
            decide(true)
            return nil
        }
        return PermissionRequest(origin: origin, kinds: kinds, settings: store, handler: decide)
    }
}
