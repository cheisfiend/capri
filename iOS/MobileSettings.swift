import AuthenticationServices
import SwiftUI

/// The settings that matter on iPhone and iPad. They are the same ones as on the Mac.
struct MobileSettings: View {
    @ObservedObject var model: BrowserModel
    @ObservedObject private var store = SettingsStore.shared
    @ObservedObject private var sync = CloudSync.shared
    @StateObject private var passkeys = Passkeys()
    @State private var isErasing = false

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Picker("Appearance", selection: $store.values.appearance) {
                        ForEach(AppearanceSetting.allCases) { Text($0.title).tag($0) }
                    }
                    Picker("Search engine", selection: $store.values.searchEngine) {
                        ForEach(SearchEngine.allCases) { Text($0.title).tag($0) }
                    }
                    Toggle("Reopen tabs from last time", isOn: $store.values.restoreSession)
                }

                Section {
                    Toggle("Sync with iCloud", isOn: sync.isAvailable ? $store.values.syncEnabled : .constant(false))
                        .disabled(!sync.isAvailable)
                    if sync.isAvailable { LabeledContent("Status", value: sync.status.text) }
                } header: { Text("iCloud") } footer: {
                    Text(sync.isAvailable ? CloudSync.Status.explanation : CloudSync.Status.unavailableExplanation)
                }

                Section {
                    Button("AutoFill Settings…") { ASSettingsHelper.openCredentialProviderAppSettings { _ in } }
                    if passkeys.state == .notAsked { Button("Allow Passkeys…") { Task { await passkeys.ask() } } }
                } header: { Text("Passwords") } footer: {
                    Text("Your passwords stay in Apple Passwords or another password app. Tap a field on a page and choose Passwords above the keyboard."
                         + (passkeys.state == .unavailable ? " Passkeys need a copy of Capri signed with Apple's web browser permission, and this one isn't." : ""))
                }

                Section("Privacy and Security") {
                    Toggle("Block trackers", isOn: $store.values.blockTrackers)
                    Toggle("Block ads", isOn: $store.values.blockAds)
                    Toggle("Ask websites not to sell or share my data", isOn: $store.values.globalPrivacyControl)
                    if WebFeatures.httpsOnly { Toggle("Use HTTPS-Only mode", isOn: $store.values.httpsOnly) }
                    Toggle("Warn about fraudulent websites", isOn: $store.values.fraudulentWebsiteWarnings)
                    Toggle("Block pop-up windows", isOn: $store.values.blockPopups)
                    Toggle("Enable JavaScript", isOn: $store.values.javaScriptEnabled)
                }

                Section {
                    NavigationLink("Websites") { WebsiteSettings() }
                } footer: {
                    Text("What you always allow a website to use, such as the camera.")
                }

                Section {
                    Button("Clear Everything…", role: .destructive) { isErasing = true }
                } footer: {
                    Text("Removes history, cookies and website data. Bookmarks, workspaces and settings are kept.")
                }
            }
            .navigationTitle("Settings")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { DoneButton() }
            .confirmationDialog("Clear all browsing data?", isPresented: $isErasing, titleVisibility: .visible) {
                Button("Clear Everything", role: .destructive) { Task { await BrowsingData.eraseAll() } }
            } message: {
                Text("This signs you out of websites and can't be undone."
                     + (sync.isOn ? " History is also cleared on your other devices that sync." : ""))
            }
        }
    }
}

/// The answers saved for websites, which can be changed or forgotten.
private struct WebsiteSettings: View {
    @ObservedObject private var store = SettingsStore.shared

    /// Notifications are left out, since pages can't send them here.
    private var kinds: [PermissionKind] {
        PermissionKind.allCases.filter { $0 != .notifications && !store.values.sites(with: $0).isEmpty }
    }

    var body: some View {
        Form {
            ForEach(kinds) { kind in
                let sites = store.values.sites(with: kind)
                Section(kind.title) {
                    ForEach(sites, id: \.origin) { site in
                        Picker(site.origin.key, selection: Binding(
                            get: { site.decision },
                            set: { store.values.setDecision($0, for: kind, origin: site.origin) }
                        )) {
                            ForEach(PermissionDecision.allCases) { Text($0.title).tag($0) }
                        }
                    }
                    .onDelete { rows in
                        for row in rows { store.values.setDecision(nil, for: kind, origin: sites[row].origin) }
                    }
                }
            }
        }
        .overlay {
            if kinds.isEmpty {
                ContentUnavailableView("No Websites Yet", systemImage: "hand.raised", description: Text("Websites you choose Always Allow for appear here."))
            }
        }
        .navigationTitle("Websites")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar { if !kinds.isEmpty { EditButton() } }
    }
}
