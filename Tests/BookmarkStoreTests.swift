import XCTest

@MainActor
final class BookmarkStoreTests: CapriTestCase {
    private let apple = URL(string: "https://www.apple.com/")!

    func testReorderMatchesListDragAndDrop() {
        var letters = ["a", "b", "c", "d", "e"]
        letters.reorder(fromOffsets: [0, 1], toOffset: 4)
        XCTAssertEqual(letters, ["c", "d", "a", "b", "e"])
        letters.reorder(fromOffsets: [4], toOffset: 0)
        XCTAssertEqual(letters, ["e", "c", "d", "a", "b"])
        letters.reorder(fromOffsets: [1], toOffset: 1)
        XCTAssertEqual(letters, ["e", "c", "d", "a", "b"])
        letters.reorder(fromOffsets: [9], toOffset: 20)
        XCTAssertEqual(letters, ["e", "c", "d", "a", "b"])
    }

    func testBookmarksAndFoldersSurviveReload() {
        let store = BookmarkStore(folder: folder)
        let work = store.addFolder(title: "Work")
        let inner = store.addFolder(title: "Inner", in: work)
        store.addBookmark(title: "Apple", url: apple, tags: ["mac", " Mac ", "", "news"], to: inner)
        store.flush()

        let reloaded = BookmarkStore(folder: folder)
        XCTAssertEqual(reloaded.allFolders.map(\.folder.title), ["Bookmarks", "Work", "Inner"])
        XCTAssertEqual(reloaded.allFolders.map(\.depth), [0, 1, 2])
        XCTAssertEqual(reloaded.allBookmarks.map(\.title), ["Apple"])
        XCTAssertEqual(reloaded.allTags, ["mac", "news"])
        XCTAssertEqual(reloaded.parent(of: reloaded.allBookmarks[0].id)?.id, inner)
    }

    func testSamePageMatchesAcrossSchemeAndWWW() {
        let store = BookmarkStore(folder: folder)
        store.addBookmark(title: "Apple", url: apple)
        XCTAssertTrue(store.isBookmarked(URL(string: "http://apple.com")))
        XCTAssertFalse(store.isBookmarked(URL(string: "https://apple.com/mac")))
    }

    func testMoveRefusesToPutAFolderInsideItself() {
        let store = BookmarkStore(folder: folder)
        let outer = store.addFolder(title: "Outer")
        let inner = store.addFolder(title: "Inner", in: outer)
        store.move(outer, to: inner)
        XCTAssertEqual(store.parent(of: outer)?.id, store.root.id)
        store.move(inner, to: store.root.id)
        XCTAssertEqual(store.root.children?.map(\.title), ["Outer", "Inner"])
    }

    func testDeleteAndSort() {
        let store = BookmarkStore(folder: folder)
        let b = store.addBookmark(title: "b", url: apple)
        store.addBookmark(title: "a", url: apple)
        store.addFolder(title: "z")
        store.sort(store.root.id, by: .name)
        XCTAssertEqual(store.root.children?.map(\.title), ["z", "a", "b"])
        store.delete([b, store.root.id])
        XCTAssertEqual(store.root.children?.map(\.title), ["z", "a"])
    }

    func testDeletingCanBeUndoneAndDoneAgain() {
        let store = BookmarkStore(folder: folder), undo = UndoManager()
        func add(_ title: String, to id: BookmarkNode.ID? = nil) -> BookmarkNode.ID {
            store.addBookmark(title: title, url: URL(string: "https://\(title).example")!, to: id)
        }
        let first = add("a"), inFolder = store.addFolder(title: "Folder"), inside = add("b", to: inFolder), last = add("c")
        let before = store.root

        // A bookmark whose folder goes too comes back inside it, once.
        store.delete([first, inFolder, inside, last], undoManager: undo)
        XCTAssertEqual(store.root.children, [])
        let new = add("new")
        undo.undo()
        XCTAssertEqual(store.root.children?.map(\.id), [first, inFolder, last, new], "What came later stays")
        XCTAssertEqual(store.node(inFolder), before.children?[1])
        undo.redo()
        XCTAssertEqual(store.root.children?.map(\.id), [new])
        undo.undo()
        XCTAssertEqual(store.root.children?.map(\.id), [first, inFolder, last, new])

        // Without its folder, an item goes to the top level.
        let removed = store.delete([inside])
        store.delete([inFolder])
        store.restore(removed)
        store.restore(removed)
        XCTAssertEqual(store.root.children?.map(\.id), [first, last, new, inside])
    }
}
