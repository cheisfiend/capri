import SwiftUI

/// The command palette (⌘K): open tabs, bookmarks, history and everything Capri can do, in one field.
struct CommandPalette: View {
    let state: BrowserWindowState
    let onClose: () -> Void

    @StateObject private var suggester = AddressSuggester()

    var body: some View {
        // Made once, since what the window shows doesn't change under the palette.
        let commands = state.paletteCommands

        SearchOverlay(
            prompt: "Search or run a command", emptyText: "Nothing found",
            rows: { rows(matching: $0, commands) }, onQuery: { suggester.update($0) }, onClose: onClose
        )
        .onAppear { state.gatherSuggestions(for: suggester) }
        .onDisappear { suggester.end() }
    }

    private func rows(matching query: String, _ commands: [PaletteCommand]) -> [SearchRow] {
        let typed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !typed.isEmpty else {
            return commands.map { row(for: $0) }
        }
        let matches = commands.map { ($0, $0.match(typed)) }
        let named = matches.filter { $0.1 == .title }.prefix(5).map { row(for: $0.0) }
        let related = matches.filter { $0.1 == .keywords }.prefix(4).map { row(for: $0.0) }
        return named + suggester.suggestions.map { row(for: $0) } + related + [fallback(for: typed)]
    }

    private func row(for command: PaletteCommand) -> SearchRow {
        SearchRow(id: command.id, icon: .symbol(command.symbol), title: command.title, detail: command.shortcut) {
            command.action()
        }
    }

    private func row(for suggestion: AddressSuggestion) -> SearchRow {
        if suggestion.source == .search {
            return SearchRow(id: suggestion.id, icon: .symbol("magnifyingglass"), title: suggestion.title,
                             detail: SettingsStore.shared.values.searchEngine.title) { state.openFromPalette(suggestion) }
        }
        let place = switch suggestion.source {
        case .tab: "Open Tab"
        case .bookmark: "Bookmark"
        case .history, .search: "History"
        }
        return SearchRow(
            id: suggestion.id, icon: .site(suggestion.url), title: suggestion.title,
            detail: "\(AddressResolver.displayString(for: suggestion.url)) · \(place)"
        ) { state.openFromPalette(suggestion) }
    }

    /// Opens the text as the address field would, so there is always something Return can do.
    private func fallback(for text: String) -> SearchRow {
        let isSearch = AddressResolver.address(for: text) == nil && InternalPage(address: text) == nil
        return SearchRow(
            id: "typed", icon: .symbol(isSearch ? "magnifyingglass" : "globe"),
            title: isSearch ? "Search for “\(text)”" : "Open \(text)",
            detail: isSearch ? SettingsStore.shared.values.searchEngine.title : ""
        ) { state.openFromPalette(typed: text) }
    }
}
