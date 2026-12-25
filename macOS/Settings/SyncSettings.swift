import SwiftUI

/// iCloud sync, off until the user turns it on.
struct SyncSettings: View {
    @ObservedObject private var store = SettingsStore.shared
    @ObservedObject private var sync = CloudSync.shared

    var body: some View {
        Form {
            Section {
                Toggle("Sync with iCloud", isOn: sync.isAvailable ? $store.values.syncEnabled : .constant(false))
                    .disabled(!sync.isAvailable)
                LabeledContent("Status") {
                    HStack {
                        Text(sync.status.text).foregroundStyle(.secondary)
                        if sync.isOn { Button("Sync Now") { sync.refresh() }.disabled(sync.status == .syncing) }
                    }
                }
            } footer: {
                Text(sync.isAvailable ? CloudSync.Status.explanation : CloudSync.Status.unavailableExplanation)
            }
            if sync.isAvailable, store.values.clearHistoryOnQuit {
                Section {} footer: { Text("History doesn't sync while “Clear history when Capri quits” is on in Privacy.") }
            }
        }
        .formStyle(.grouped)
        .frame(height: 260)
    }
}
