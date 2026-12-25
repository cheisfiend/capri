import SwiftUI
import WebKit

/// Capri's Settings window (⌘,).
struct SettingsView: View {
    var body: some View {
        TabView {
            GeneralSettings()
                .tabItem { Label("General", systemImage: "gearshape") }
            PrivacySettings()
                .tabItem { Label("Privacy", systemImage: "hand.raised") }
            PasswordSettings()
                .tabItem { Label("Passwords", systemImage: "key") }
            WebsitesSettings()
                .tabItem { Label("Websites", systemImage: "globe") }
            NotificationSettings()
                .tabItem { Label("Notifications", systemImage: "bell.badge") }
            SecuritySettings()
                .tabItem { Label("Security", systemImage: "lock.shield") }
            SyncSettings()
                .tabItem { Label("iCloud", systemImage: "icloud") }
            AdvancedSettings()
                .tabItem { Label("Advanced", systemImage: "gearshape.2") }
        }
        .frame(width: 660)
    }
}

// MARK: - General

private struct GeneralSettings: View {
    @ObservedObject private var store = SettingsStore.shared
    @StateObject private var defaultBrowser = DefaultBrowser()

    var body: some View {
        Form {
            Section {
                LabeledContent("Default browser") {
                    if defaultBrowser.isDefault {
                        Text("Capri is your default browser")
                    } else {
                        Button("Make Capri the Default…") { Task { await defaultBrowser.makeDefault() } }
                    }
                }
            }

            Section {
                Picker("Appearance", selection: $store.values.appearance) {
                    ForEach(AppearanceSetting.allCases) { Text($0.title).tag($0) }
                }
                .pickerStyle(.segmented)
            }

            Section {
                Picker("Search engine", selection: $store.values.searchEngine) {
                    ForEach(SearchEngine.allCases) { Text($0.title).tag($0) }
                }
            } footer: {
                Text("Used when what you type in the address field isn't an address.")
            }

            Section {
                Toggle("Reopen windows and tabs from last time", isOn: $store.values.restoreSession)
                    .disabled(store.values.clearHistoryOnQuit)
            } footer: {
                Text(store.values.clearHistoryOnQuit
                     ? "Unavailable while “Clear history when Capri quits” is on in Privacy."
                     : "Private windows are never reopened.")
            }

            Section {
                Picker("New windows and tabs open with", selection: $store.values.newPage) {
                    ForEach(NewPageSetting.allCases) { Text($0.title).tag($0) }
                }
                TextField("Homepage", text: $store.values.homepage, prompt: Text("https://example.com"))
                    .disabled(store.values.newPage != .homepage)
            }
        }
        .formStyle(.grouped)
        .frame(height: 500)
        .onAppear { defaultBrowser.refresh() }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            defaultBrowser.refresh()
        }
    }
}

// MARK: - Privacy

private struct PrivacySettings: View {
    @ObservedObject private var store = SettingsStore.shared
    @State private var showingWebsiteData = false
    @State private var confirmRemoveData = false
    @State private var confirmEraseAll = false
    @State private var working = false

    var body: some View {
        Form {
            Section("Tracking") {
                Toggle("Block trackers", isOn: $store.values.blockTrackers)
                Toggle("Block ads", isOn: $store.values.blockAds)
                Toggle("Ask websites not to sell or share my data (Global Privacy Control)",
                       isOn: $store.values.globalPrivacyControl)
            }

            BlockListsSection()

            if !store.values.blockerExceptions.isEmpty {
                Section("Blocking is off for these websites") {
                    ForEach(store.values.blockerExceptions.sorted(), id: \.self) { host in
                        HStack {
                            FaviconView(url: URL(string: "https://\(host)"))
                            Text(host)
                            Spacer()
                            Button("Turn Blocking Back On") {
                                store.values.setBlocksContent(true, on: host)
                            }
                            .buttonStyle(.link)
                        }
                    }
                }
            }

            Section("History") {
                Toggle("Clear history when Capri quits", isOn: $store.values.clearHistoryOnQuit)
            }

            Section {
                LabeledContent("Cookies and website data") {
                    Button("Manage Website Data…") { showingWebsiteData = true }
                }
                LabeledContent("Remove all cookies, caches and site storage") {
                    Button("Remove All Website Data…") { confirmRemoveData = true }
                }
                LabeledContent("Erase history, website data and site icons") {
                    Button("Erase All Browsing Data…", role: .destructive) { confirmEraseAll = true }
                }
            } header: {
                Text("Website Data")
            } footer: {
                Text("Removing website data signs you out of websites. Bookmarks, workspaces and settings are kept.")
            }
            .disabled(working)
        }
        .formStyle(.grouped)
        .frame(height: 500)
        .sheet(isPresented: $showingWebsiteData) {
            WebsiteDataView()
        }
        .confirmationDialog("Remove all website data?", isPresented: $confirmRemoveData) {
            Button("Remove Now", role: .destructive) {
                run { await BrowsingData.removeAllWebsiteData() }
            }
        } message: {
            Text("This removes cookies, caches and storage for every website, and signs you out of them. It can't be undone.")
        }
        .confirmationDialog("Erase all browsing data?", isPresented: $confirmEraseAll) {
            Button("Erase", role: .destructive) {
                run { await BrowsingData.eraseAll() }
            }
        } message: {
            Text("This erases your history, recently closed tabs, saved site icons, and all cookies, caches and website storage. Bookmarks, workspaces and settings are kept. It can't be undone.")
        }
    }

    private func run(_ work: @escaping @MainActor () async -> Void) {
        working = true
        Task {
            await work()
            working = false
        }
    }
}

/// Where the block lists come from, how old they are, and whether they are kept up to date.
private struct BlockListsSection: View {
    @ObservedObject private var store = SettingsStore.shared
    @ObservedObject private var blockers = ContentBlockers.shared

    var body: some View {
        Section {
            Toggle("Keep the block lists up to date", isOn: $store.values.updateBlockLists)
            LabeledContent {
                Button("Update Now") { Task { await blockers.update() } }
                    .disabled(blockers.updateState == .updating)
            } label: {
                Text("EasyList and EasyPrivacy")
                Text(status)
            }
        } header: {
            Text("Block Lists")
        } footer: {
            Text("Capri looks for new lists at easylist.to every four days. The lists are made by [the EasyList authors](https://easylist.to/) and used under the GNU GPL v3.")
        }
        .disabled(!store.values.blockTrackers && !store.values.blockAds)
    }

    private var status: String {
        switch blockers.updateState {
        case .updating: return "Updating…"
        case .failed: return "The update didn't work. The current lists are still in use."
        case .idle:
            guard let date = blockers.listDate else { return "In use" }
            return "From \(date.formatted(date: .long, time: .omitted))"
        }
    }
}

// MARK: - Websites

private struct WebsitesSettings: View {
    @ObservedObject private var store = SettingsStore.shared
    @State private var kind: PermissionKind = .camera

    private var sites: [String] {
        store.values.sitePermissions
            .filter { $0.value[kind] != nil }
            .map(\.key)
            .sorted()
    }

    var body: some View {
        Form {
            Section {
                Picker("Permission", selection: $kind) {
                    ForEach(PermissionKind.allCases) { kind in
                        Label(kind.title, systemImage: kind.symbolName).tag(kind)
                    }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
            }

            Section {
                Picker("When a website asks to \(kind.requestPhrase)", selection: defaultBinding) {
                    ForEach(PermissionDecision.allCases) { Text($0.title).tag($0) }
                }
            } footer: {
                if kind == .location {
                    Text("Websites can ask for your location on macOS 27 and later. macOS also asks once whether Capri may use Location Services.")
                } else if kind == .camera || kind == .microphone {
                    Text("macOS also asks once whether Capri may use the \(kind.title.lowercased()).")
                }
            }

            Section("Websites") {
                if sites.isEmpty {
                    Text("No websites yet. Answers you ask Capri to remember appear here.")
                        .foregroundStyle(.secondary)
                } else {
                    ForEach(sites, id: \.self) { host in
                        HStack {
                            FaviconView(url: URL(string: "https://\(host)"))
                            Text(host)
                            Spacer()
                            Picker(host, selection: siteBinding(host)) {
                                ForEach(PermissionDecision.allCases) { Text($0.title).tag($0) }
                            }
                            .labelsHidden()
                            .fixedSize()
                            Button {
                                store.values.setDecision(nil, for: kind, host: host)
                            } label: {
                                Image(systemName: "minus.circle")
                            }
                            .buttonStyle(.borderless)
                            .help("Forget \(host)")
                        }
                    }
                }
            }
        }
        .formStyle(.grouped)
        .frame(height: 460)
    }

    private var defaultBinding: Binding<PermissionDecision> {
        Binding(
            get: { store.values.defaultDecision(for: kind) },
            set: { store.values.defaultPermissions[kind] = $0 }
        )
    }

    private func siteBinding(_ host: String) -> Binding<PermissionDecision> {
        Binding(
            get: { store.values.sitePermissions[host]?[kind] ?? .ask },
            set: { store.values.setDecision($0, for: kind, host: host) }
        )
    }
}

// MARK: - Notifications

private struct NotificationSettings: View {
    @ObservedObject private var store = SettingsStore.shared

    private var sites: [(host: String, decision: PermissionDecision)] {
        store.values.sitePermissions.compactMap { host, kinds in
            kinds[.notifications].map { (host, $0) }
        }
        .sorted { $0.host < $1.host }
    }

    var body: some View {
        Form {
            Section {
                Toggle("Allow websites to ask to send notifications", isOn: $store.values.allowNotifications)
            } footer: {
                Text("When this is off, no website can show notifications or ask to.")
            }

            Section("Websites") {
                if sites.isEmpty {
                    Text("No websites have asked yet.")
                        .foregroundStyle(.secondary)
                } else {
                    ForEach(sites, id: \.host) { site in
                        HStack {
                            FaviconView(url: URL(string: "https://\(site.host)"))
                            Text(site.host)
                            Spacer()
                            Picker(site.host, selection: Binding(
                                get: { site.decision },
                                set: { store.values.setDecision($0, for: .notifications, host: site.host) }
                            )) {
                                ForEach(PermissionDecision.allCases) { Text($0.title).tag($0) }
                            }
                            .labelsHidden()
                            .fixedSize()
                            Button {
                                store.values.setDecision(nil, for: .notifications, host: site.host)
                            } label: {
                                Image(systemName: "minus.circle")
                            }
                            .buttonStyle(.borderless)
                            .help("Forget \(site.host)")
                        }
                    }
                }
            }
            .disabled(!store.values.allowNotifications)

            Section {
                LabeledContent("How Capri's notifications look") {
                    Button("Open System Settings…") {
                        if let url = URL(string: "x-apple.systempreferences:com.apple.Notifications-Settings.extension") {
                            NSWorkspace.shared.open(url)
                        }
                    }
                }
            } footer: {
                Text("Banners, sounds and Focus are set for Capri as a whole in System Settings › Notifications.")
            }
        }
        .formStyle(.grouped)
        .frame(height: 420)
    }
}

// MARK: - Security

private struct SecuritySettings: View {
    @ObservedObject private var store = SettingsStore.shared

    var body: some View {
        Form {
            Section {
                Toggle("Use HTTPS-Only mode", isOn: WebFeatures.httpsOnly ? $store.values.httpsOnly : .constant(false))
                    .disabled(!WebFeatures.httpsOnly)
            } footer: {
                Text(!WebFeatures.httpsOnly ? "Requires macOS 15.2 or later." : "Capri opens every site over an encrypted connection, and warns you before opening one that only works without encryption.")
            }

            Section {
                Toggle("Warn when visiting a fraudulent website", isOn: $store.values.fraudulentWebsiteWarnings)
                Toggle("Block pop-up windows", isOn: $store.values.blockPopups)
            } footer: {
                Text("Fraud warnings use Safe Browsing; the addresses you visit aren't sent. Pages can still open windows when you click a link. Changes apply to new windows.")
            }

            Section {
                Toggle("Enhanced security", isOn: $store.values.enhancedSecurity)
                    .disabled(!WebFeatures.enhancedSecurity)
            } footer: {
                Text(WebFeatures.enhancedSecurity
                     ? "Turns off the JavaScript just-in-time compiler and adds memory protections, which blocks many attacks on the browser itself. Some sites may run slower."
                     : "Requires macOS 26.4 or later.")
            }

            Section {
                LabeledContent("Certificates") {
                    Text("Sites with invalid certificates are always blocked.")
                        .foregroundStyle(.secondary)
                }
            }
        }
        .formStyle(.grouped)
        .frame(height: 440)
    }
}

// MARK: - Advanced

private struct AdvancedSettings: View {
    @ObservedObject private var store = SettingsStore.shared

    var body: some View {
        Form {
            Section {
                Toggle("Enable JavaScript", isOn: $store.values.javaScriptEnabled)
            } footer: {
                Text("Many websites don't work without JavaScript.")
            }

            Section {
                Toggle("Allow Web Inspector", isOn: $store.values.webInspectorEnabled)
            } footer: {
                Text("Adds Inspect Element to the page's context menu, for web developers. ⌥⌘I opens the inspector, and turns this on.")
            }
        }
        .formStyle(.grouped)
        .frame(height: 260)
    }
}

// MARK: - Website data

/// Lists the websites that have stored data, with search and removal per site.
struct WebsiteDataView: View {
    @Environment(\.dismiss) private var dismiss
    @State private var records: [WKWebsiteDataRecord] = []
    @State private var selection = Set<String>()
    @State private var query = ""
    @State private var loading = true

    private var filtered: [WKWebsiteDataRecord] {
        let trimmed = query.trimmingCharacters(in: .whitespaces)
        let sorted = records.sorted { $0.displayName.localizedStandardCompare($1.displayName) == .orderedAscending }
        guard !trimmed.isEmpty else { return sorted }
        return sorted.filter { $0.displayName.localizedCaseInsensitiveContains(trimmed) }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("Website Data")
                    .font(.headline)
                Spacer()
                PageSearchField(prompt: "Search", text: $query)
            }
            Text("These websites have stored cookies, caches or other data on this Mac.")
                .font(.callout)
                .foregroundStyle(.secondary)

            List(filtered, id: \.displayName, selection: $selection) { record in
                HStack {
                    FaviconView(url: URL(string: "https://\(record.displayName)"))
                    Text(record.displayName)
                    Spacer()
                    Text(Self.describe(record.dataTypes))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            .overlay {
                if loading {
                    ProgressView()
                } else if filtered.isEmpty {
                    Text(records.isEmpty ? "No website data" : "No matches")
                        .foregroundStyle(.secondary)
                }
            }
            .frame(minHeight: 280)
            .onDeleteCommand { remove(selection) }

            HStack {
                Button("Remove") { remove(selection) }
                    .disabled(selection.isEmpty)
                Button("Remove All") { remove(Set(records.map(\.displayName))) }
                    .disabled(records.isEmpty)
                Spacer()
                Button("Done") { dismiss() }
                    .keyboardShortcut(.defaultAction)
            }
        }
        .padding(20)
        .frame(width: 560, height: 460)
        .task { await reload() }
    }

    private func reload() async {
        loading = true
        records = await WKWebsiteDataStore.default().dataRecords(ofTypes: BrowsingData.allWebsiteDataTypes)
        loading = false
    }

    private func remove(_ names: Set<String>) {
        let doomed = records.filter { names.contains($0.displayName) }
        guard !doomed.isEmpty else { return }
        Task {
            await WKWebsiteDataStore.default().removeData(ofTypes: BrowsingData.allWebsiteDataTypes, for: doomed)
            selection.subtract(names)
            await reload()
        }
    }

    private static func describe(_ types: Set<String>) -> String {
        var parts: [String] = []
        if types.contains(WKWebsiteDataTypeCookies) { parts.append("Cookies") }
        if types.contains(where: { $0.localizedCaseInsensitiveContains("Cache") }) { parts.append("Cache") }
        if types.contains(where: { $0.localizedCaseInsensitiveContains("Storage") || $0.contains("IndexedDB") || $0.contains("Database") }) {
            parts.append("Storage")
        }
        return parts.isEmpty ? "Data" : parts.joined(separator: ", ")
    }
}
