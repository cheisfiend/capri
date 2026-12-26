import CloudKit
import Combine
import Foundation

/// iCloud sync as the user sees it: on or off, and how it is going.
@MainActor
final class CloudSync: ObservableObject {

    static let shared = CloudSync()

    enum Status: Equatable {
        /// This build of Capri isn't signed for iCloud.
        case unavailable
        case off
        case syncing
        case upToDate(Date)
        case problem(String)
    }

    @Published private(set) var status: Status

    private let container: String?
    private let settings: SettingsStore
    private let makeCoordinator: @MainActor () -> SyncCoordinator
    private var coordinator: SyncCoordinator?
    private var transport: CloudTransport?
    private var observer: AnyCancellable?

    init(container: String? = AppCapabilities.iCloudContainer, settings: SettingsStore? = nil) {
        self.container = container
        self.settings = settings ?? .shared
        status = container == nil ? .unavailable : .off
        makeCoordinator = {
            SyncCoordinator(bookmarks: .shared, history: .shared, workspaces: .shared, settings: .shared)
        }
    }

    var isAvailable: Bool { container != nil }
    var isOn: Bool { transport != nil }

    /// For questions about clearing history, which reaches further than this device while sync is on.
    var clearingNote: String {
        isOn ? " With iCloud sync on, history is also cleared on your other devices." : ""
    }

    /// Follows the setting. Does nothing at all in a build without iCloud.
    func start() {
        guard isAvailable, observer == nil else { return }
        observer = settings.$values.map(\.syncEnabled).removeDuplicates().sink { [weak self] isOn in
            // The new value arrives before the change is made, so act once it has been.
            Task { @MainActor in
                guard let self, self.settings.values.syncEnabled == isOn else { return }
                if isOn { self.turnOn() } else { self.turnOff() }
            }
        }
    }

    /// Gets what is new, such as when the user comes back to Capri.
    func refresh() {
        guard let transport else { return }
        Task { await transport.syncNow() }
    }

    /// Saves where sync was, when the app is about to quit.
    func flush() { coordinator?.flush() }

    private func turnOn() {
        guard let container, transport == nil else { return }
        status = .syncing
        let coordinator = self.coordinator ?? makeCoordinator()
        self.coordinator = coordinator
        let transport = CloudTransport(container: container, coordinator: coordinator) { [weak self] in self?.handle($0) }
        self.transport = transport
        coordinator.transport = transport
        coordinator.start()
        Task {
            if let status = try? await CKContainer(identifier: container).accountStatus(), status != .available {
                self.status = .problem(status == .noAccount ? "Sign in to iCloud in Settings to sync." : "iCloud isn't available right now.")
            }
            await transport.syncNow()
        }
    }

    private func turnOff() {
        transport?.stop()
        coordinator?.stop()
        transport = nil
        status = .off
    }

    private func handle(_ event: CloudTransport.Event) {
        guard isOn else { return }
        switch event {
        case .working: status = .syncing
        case .finished: status = .upToDate(.now)
        case .failed(let message): status = .problem(message)
        case .accountChanged:
            // What is on this device stays, but it isn't sent to another account by itself.
            stopAndForget(because: "The iCloud account changed. Turn sync on to use this one.")
        case .dataDeleted:
            stopAndForget(because: "Capri's data was deleted from iCloud, so sync was turned off.")
        }
    }

    private func stopAndForget(because message: String) {
        turnOff()
        coordinator?.reset()
        settings.values.syncEnabled = false
        status = .problem(message)
    }
}
