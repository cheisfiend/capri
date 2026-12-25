import Foundation

/// Something the command palette can do.
struct PaletteCommand: Identifiable {
    let title: String
    let symbol: String
    /// Other words people may type for it.
    var keywords = ""
    var shortcut = ""
    let action: @MainActor () -> Void

    var id: String { "command." + title }

    enum Match: Int {
        /// Every word typed starts a word in the title.
        case title
        /// Some of them only start one of the keywords.
        case keywords
    }

    /// How well what was typed fits, or nil when it doesn't. Every word has to start a word.
    func match(_ query: String) -> Match? {
        let typed = Self.words(query)
        guard !typed.isEmpty else { return nil }
        let title = Self.words(title), all = title + Self.words(keywords)
        if typed.allSatisfy({ word in title.contains { $0.hasPrefix(word) } }) { return .title }
        return typed.allSatisfy { word in all.contains { $0.hasPrefix(word) } } ? .keywords : nil
    }

    private static func words(_ text: String) -> [String] {
        text.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
            .split { !$0.isLetter && !$0.isNumber }.map(String.init)
    }
}
