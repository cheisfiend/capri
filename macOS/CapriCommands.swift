import SwiftUI

/// Menu bar items and keyboard shortcuts. They act on the frontmost Capri window.
struct CapriCommands: Commands {
    @FocusedObject private var window: BrowserWindowState?

    var body: some Commands {
        // File
        CommandGroup(after: .newItem) {
            Button("New Tab") { window?.newTab() }
                .keyboardShortcut("t", modifiers: .command)
                .disabled(window == nil)

            Button("Open Location…") { window?.focusAddress() }
                .keyboardShortcut("l", modifiers: .command)
                .disabled(window == nil)

            Divider()

            // Listed before the system's Close item, so ⌘W closes a tab first.
            Button("Close Tab") { window?.closeSelectedTab() }
                .keyboardShortcut("w", modifiers: .command)
                .disabled(window == nil)
        }

        // View
        CommandGroup(before: .toolbar) {
            Button(window?.panel.isPinned == true ? "Unpin Side Panel" : "Pin Side Panel") {
                window?.panel.togglePinned()
            }
            .keyboardShortcut("\\", modifiers: .command)
            .disabled(window == nil)

            Button("Reload Page") { window?.reload() }
                .keyboardShortcut("r", modifiers: .command)
                .disabled(window?.selectedTab?.url == nil)

            Divider()
        }

        // Navigation and tabs
        CommandMenu("History") {
            Button("Back") { window?.goBack() }
                .keyboardShortcut("[", modifiers: .command)
                .disabled(window == nil)

            Button("Forward") { window?.goForward() }
                .keyboardShortcut("]", modifiers: .command)
                .disabled(window == nil)
        }

        CommandGroup(before: .windowList) {
            Button("Show Next Tab") { window?.tabs.selectNext() }
                .keyboardShortcut("]", modifiers: [.command, .shift])
                .disabled(window == nil)

            Button("Show Previous Tab") { window?.tabs.selectPrevious() }
                .keyboardShortcut("[", modifiers: [.command, .shift])
                .disabled(window == nil)

            ForEach(1..<10) { number in
                Button("Show Tab \(number)") {
                    guard let tabs = window?.tabs else { return }
                    // ⌘9 always means the last tab, as in Safari.
                    tabs.select(index: number == 9 ? tabs.tabs.count - 1 : number - 1)
                }
                .keyboardShortcut(KeyEquivalent(Character("\(number)")), modifiers: .command)
                .disabled(window == nil)
            }

            Divider()
        }
    }
}
