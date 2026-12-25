import XCTest

@MainActor
final class BookmarkHTMLTests: CapriTestCase {

    func testExportedBookmarksComeBackTheSame() throws {
        let store = BookmarkStore(folder: folder)
        let work = store.addFolder(title: "Work & <Play>")
        store.addFolder(title: "Empty", in: work)
        store.addBookmark(title: "\"Quotes\" & émoji 🏝️", url: URL(string: "https://example.com/?a=1&b=%22x%22")!, tags: ["one", "two words"], to: work)
        store.addBookmark(title: "Top", url: URL(string: "http://example.org/")!)

        let imported = try XCTUnwrap(BookmarkHTML.read(BookmarkHTML.export(store.root)))
        XCTAssertEqual(imported.bookmarkCount, 2)
        XCTAssertEqual(imported.skippedCount, 0)
        func outline(_ nodes: [BookmarkNode]) -> [String] {
            nodes.flatMap { node in
                ["\(node.title)|\(node.url?.absoluteString ?? "-")|\(node.tags)|\(Int(node.dateAdded.timeIntervalSince1970))"]
                    + (node.children.map { ["("] + outline($0) + [")"] } ?? [])
            }
        }
        XCTAssertEqual(outline(imported.nodes), outline(store.root.children ?? []))
    }

    func testChromeFile() throws {
        let imported = try XCTUnwrap(BookmarkHTML.read("""
        <!DOCTYPE NETSCAPE-Bookmark-file-1>
        <!-- <A HREF="https://comment.example/">Not this</A> -->
        <TITLE>Bookmarks</TITLE><H1>Bookmarks</H1>
        <DL><p>
            <DT><H3 ADD_DATE="1700000000" LAST_MODIFIED="0" PERSONAL_TOOLBAR_FOLDER="true">Bookmarks bar</H3>
            <DL><p>
                <DT><A HREF="https://www.apple.com/" ADD_DATE="1700000001" ICON="data:image/png;base64,AA>BB==">Apple &#39;A&#x27; &amp; co</A>
                <DT><A HREF="javascript:alert(1)">Script</A>
                <DT><H3>Inner</H3>
                <DL><p>
                </DL><p>
            </DL><p>
            <DT><A HREF='https://example.com/' ADD_DATE="1700000002000000">Outside</A>
        </DL><p>
        """))
        XCTAssertEqual(imported.nodes.map(\.title), ["Bookmarks bar", "Outside"])
        XCTAssertEqual(imported.nodes[0].children?.map(\.title), ["Apple 'A' & co", "Inner"])
        XCTAssertEqual(imported.nodes[0].dateAdded, Date(timeIntervalSince1970: 1_700_000_000))
        XCTAssertEqual(imported.nodes[1].dateAdded, Date(timeIntervalSince1970: 1_700_000_002))
        XCTAssertEqual([imported.bookmarkCount, imported.skippedCount], [2, 1])
    }

    func testSafariFile() throws {
        // Safari leaves out the outer list and the dates.
        let imported = try XCTUnwrap(BookmarkHTML.read("""
        <!DOCTYPE NETSCAPE-Bookmark-file-1>
        <HTML><META HTTP-EQUIV="Content-Type" CONTENT="text/html; charset=UTF-8"><Title>Bookmarks</Title><H1>Bookmarks</H1>
        <DT><H3 FOLDED>Favorites</H3>
        <DL><p>
            <DT><A HREF="https://www.apple.com/">Apple</A>
        </DL><p>
        <DT><H3 FOLDED id="com.apple.ReadingList">Reading List</H3>
        <DL><p>
            <DT><A HREF="https://example.com/"></A>
        </DL><p>
        </HTML>
        """))
        XCTAssertEqual(imported.nodes.map(\.title), ["Favorites", "Reading List"])
        XCTAssertEqual(imported.nodes.map { $0.children?.count }, [1, 1])
        XCTAssertFalse(imported.nodes[1].children![0].title.isEmpty)
    }

    func testDamagedAndUnrelatedFiles() throws {
        XCTAssertNil(BookmarkHTML.read("Just some text"))
        XCTAssertNil(BookmarkHTML.read("<html><body><p>Hello</p></body></html>"))
        // End tags are missing and there is one too many.
        let imported = try XCTUnwrap(BookmarkHTML.read("""
        </DL><DL><DT><H3>One<DL><DT><A HREF="https://a.example/">A<DT><A HREF="https://b.example/">B</A></DL></DL></DL><DT><A HREF="https://c.example/">C</A><A HREF="https://d.example
        """))
        XCTAssertEqual(imported.nodes.map(\.title), ["One", "C", "d.example"])
        XCTAssertEqual(imported.nodes[0].children?.map(\.title), ["A", "B"])
        // Endlessly nested lists shouldn't bring Capri down.
        XCTAssertNotNil(BookmarkHTML.read(String(repeating: "<DT><H3>x</H3><DL>", count: 50_000)))
    }

    func testImportGoesInItsOwnFolder() {
        let store = BookmarkStore(folder: folder)
        store.addFolder(title: "Mine")
        store.addImported([.bookmark("A", url: URL(string: "https://a.example/")!)], folderTitle: "Imported Bookmarks")
        XCTAssertEqual(store.root.children?.map(\.title), ["Mine", "Imported Bookmarks"])
        XCTAssertEqual(store.allBookmarks.count, 1)
    }
}
