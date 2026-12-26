import XCTest

@MainActor
final class AddressSuggestionsTests: CapriTestCase {
    private func url(_ string: String) -> URL { URL(string: string)! }

    private func visits(_ address: String, _ title: String, count: Int = 1, daysAgo: Double = 1) -> [HistoryEntry] {
        (0..<count).map { _ in
            HistoryEntry(url: url(address), title: title, visitedAt: .now.addingTimeInterval(-daysAgo * 86_400))
        }
    }

    private func found(_ query: String, tabs: [SuggestionIndex.Tab] = [], bookmarks: [BookmarkNode] = [],
                       history: [HistoryEntry] = []) -> [String] {
        SuggestionIndex(tabs: tabs, bookmarks: bookmarks, history: history)
            .suggestions(for: query).map { AddressResolver.displayString(for: $0.url) }
    }

    func testTheStartOfAnAddressBeatsAMatchInside() {
        let history = visits("https://news.example.com/github", "Example") + visits("https://github.com", "GitHub")
            + visits("https://notgithub.org", "Other")
        XCTAssertEqual(found("git", history: history).first, "github.com")
        XCTAssertEqual(found("https://www.git", history: history).first, "github.com", "What comes before the host is ignored")
    }

    func testOftenAndLatelyVisitedPagesComeFirst() {
        let often = visits("https://maps.example/a", "Maps", count: 20) + visits("https://maps.example/b", "Maps")
        XCTAssertEqual(found("maps", history: often), ["maps.example/a", "maps.example/b"])
        let lately = visits("https://maps.example/a", "Maps", daysAgo: 90) + visits("https://maps.example/b", "Maps", daysAgo: 0)
        XCTAssertEqual(found("maps", history: lately), ["maps.example/b", "maps.example/a"])
    }

    func testEveryWordHasToMatchTheTitleTheAddressOrATag() {
        let bookmarks = [
            BookmarkNode.bookmark("Café Guide", url: url("https://food.example/rome"), tags: ["travel"]),
            BookmarkNode.bookmark("Cafés of Paris", url: url("https://food.example/paris")),
        ]
        XCTAssertEqual(found("cafe rome", bookmarks: bookmarks), ["food.example/rome"], "Accents don't matter")
        XCTAssertEqual(found("travel", bookmarks: bookmarks), ["food.example/rome"])
        XCTAssertEqual(found("cafe berlin", bookmarks: bookmarks), [])
        XCTAssertEqual(found("  ", bookmarks: bookmarks), [])
    }

    func testAPageIsSuggestedOnceAsItsBestSource() {
        let tab = SuggestionIndex.Tab(id: UUID(), title: "Apple", url: url("https://www.apple.com/"))
        let bookmark = BookmarkNode.bookmark("Apple", url: url("http://apple.com"))
        let history = visits("https://apple.com/#top", "Apple")
        let all = SuggestionIndex(tabs: [tab], bookmarks: [bookmark], history: history).suggestions(for: "apple")
        XCTAssertEqual(all.map(\.source), [.tab(tab.id)])
        let saved = SuggestionIndex(tabs: [], bookmarks: [bookmark], history: history).suggestions(for: "apple")
        XCTAssertEqual(saved.map(\.source), [.bookmark])
    }

    func testAFullHistoryIsFastToSearch() {
        let history = (0..<HistoryStore.limit).map {
            HistoryEntry(url: url("https://site\($0 % 700).example/page/\($0)"), title: "Page number \($0)", visitedAt: .now)
        }
        let index = SuggestionIndex(tabs: [], bookmarks: [], history: history)
        let start = Date.now
        XCTAssertEqual(index.suggestions(for: "page 1234").count, 6)
        XCTAssertLessThan(Date.now.timeIntervalSince(start), 1)
    }

    func testMovingThroughSuggestions() async {
        let suggester = AddressSuggester()
        suggester.begin(tabs: [], bookmarks: [.bookmark("A", url: url("https://a.example")), .bookmark("B", url: url("https://b.example"))], history: [])
        suggester.update("example")
        await wait("suggestions") { suggester.suggestions.count == 2 }
        XCTAssertNil(suggester.selected, "Return opens what was typed until a suggestion is chosen")
        suggester.moveSelection(by: 1)
        XCTAssertEqual(suggester.selected, suggester.suggestions[0])
        suggester.moveSelection(by: -2)
        XCTAssertEqual(suggester.selected, suggester.suggestions[1])
        suggester.update("example.")
        XCTAssertNil(suggester.selected)
        suggester.end()
        XCTAssertFalse(suggester.isActive)
    }

    func testAnAddressThatCouldBeAFileOffersASearch() async {
        let suggester = AddressSuggester()
        suggester.begin(tabs: [], bookmarks: [.bookmark("Readme", url: url("https://a.example/readme.md"))], history: [])
        suggester.update("readme.md")
        await wait("suggestions") { suggester.suggestions.count == 2 }
        XCTAssertEqual(suggester.suggestions.map(\.source), [.search, .bookmark])
        XCTAssertEqual(suggester.suggestions[0].url, SettingsStore.shared.values.searchURL(for: "readme.md"))
        suggester.end()
    }
}
