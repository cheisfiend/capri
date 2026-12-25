import Foundation

/// A bookmark or folder on its own, so two devices can change different ones at the same time.
struct BookmarkRecord: Codable, Equatable, Sendable {
    var title: String
    var url: URL?
    var tags: [String]
    var dateAdded: Date
    var isFolder: Bool
    /// The folder it is in, or nil at the top level. That folder may not have arrived yet.
    var parent: String?
    /// Where it comes among the others in its folder. Moving one item only changes its own number.
    var position: Double
}

/// Turns the tree of bookmarks into records and back.
enum BookmarkTree {

    // MARK: - Records to tree

    /// Puts the tree together. Every record ends up in it exactly once, whatever two devices did:
    /// an item whose folder is gone, or a folder that was moved into itself, goes to the top level.
    static func build(_ records: [String: BookmarkRecord]) -> [BookmarkNode] {
        let groups = grouped(records)
        func nodes(in parent: String?) -> [BookmarkNode] {
            (groups[parent] ?? []).compactMap { key in
                guard let record = records[key], let id = UUID(uuidString: key) else { return nil }
                return BookmarkNode(id: id, title: record.title, url: record.url, tags: record.tags, dateAdded: record.dateAdded,
                                    children: record.isFolder ? nodes(in: key) : nil)
            }
        }
        return nodes(in: nil)
    }

    /// The keys in each folder, in order.
    private static func grouped(_ records: [String: BookmarkRecord]) -> [String?: [String]] {
        let parents = effectiveParents(records)
        return Dictionary(grouping: records.keys) { parents[$0] ?? nil }.mapValues { keys in
            keys.sorted { a, b in
                let (first, second) = (records[a]!.position, records[b]!.position)
                return first == second ? a < b : first < second
            }
        }
    }

    /// Where each item really goes.
    static func effectiveParents(_ records: [String: BookmarkRecord]) -> [String: String?] {
        func parent(of key: String) -> String? {
            guard let parent = records[key]?.parent, records[parent]?.isFolder == true else { return nil }
            return parent
        }
        /// Folders that lead to the top level.
        var grounded = Set<String>()
        /// Folders taken out of a loop. Every device picks the same one.
        var cut = Set<String>()
        for start in records.keys.sorted() where records[start]!.isFolder {
            var path: [String] = [], onPath = Set<String>()
            var current: String? = start
            while let key = current, !grounded.contains(key) {
                if onPath.contains(key) {
                    cut.insert(path[path.firstIndex(of: key)!...].min()!)
                    break
                }
                path.append(key)
                onPath.insert(key)
                current = parent(of: key)
            }
            grounded.formUnion(path)
        }
        return Dictionary(uniqueKeysWithValues: records.keys.map { ($0, cut.contains($0) ? nil : parent(of: $0)) })
    }

    // MARK: - Tree to records

    /// Writes the tree as records, changing as few of the previous ones as possible.
    static func flatten(_ children: [BookmarkNode], previous: [String: BookmarkRecord]) -> [String: BookmarkRecord] {
        let parents = effectiveParents(previous)
        var result: [String: BookmarkRecord] = [:]
        func add(_ nodes: [BookmarkNode], to parent: String?) {
            let keys = nodes.map(\.id.uuidString)
            let positions = positions(for: keys.map { key in
                previous[key].flatMap { parents[key] == .some(parent) ? $0.position : nil }
            }, keys: keys)
            for (index, node) in nodes.enumerated() {
                let key = keys[index]
                var record = BookmarkRecord(title: node.title, url: node.url, tags: node.tags, dateAdded: node.dateAdded,
                                            isFolder: node.isFolder, parent: parent, position: positions[index])
                // An item waiting for its folder keeps asking for it.
                if let old = previous[key], parents[key] == .some(parent) { record.parent = old.parent }
                result[key] = record
                if let children = node.children { add(children, to: key) }
            }
        }
        add(children, to: nil)
        return result
    }

    /// Numbers that put items in order. As many as possible keep the one they had.
    static func positions(for old: [Double?], keys: [String]) -> [Double] {
        // The longest run that is already in order stays; the rest fit in between.
        var ends: [Int] = [], before = [Int?](repeating: nil, count: old.count)
        func isBefore(_ a: Int, _ b: Int) -> Bool { old[a]! == old[b]! ? keys[a] < keys[b] : old[a]! < old[b]! }
        for index in old.indices where old[index] != nil {
            let place = ends.firstIndex { !isBefore($0, index) } ?? ends.count
            if place > 0 { before[index] = ends[place - 1] }
            if place == ends.count { ends.append(index) } else { ends[place] = index }
        }
        var kept = Set<Int>()
        var current = ends.last
        while let index = current {
            kept.insert(index)
            current = before[index]
        }

        var result = old.indices.map { kept.contains($0) ? old[$0]! : 0 }
        var index = 0
        while index < result.count {
            guard !kept.contains(index) else {
                index += 1
                continue
            }
            var end = index
            while end < result.count, !kept.contains(end) { end += 1 }
            let count = Double(end - index)
            let low = index > 0 ? result[index - 1] : nil, high = end < result.count ? result[end] : nil
            let start: Double, step: Double
            switch (low, high) {
            case let (low?, high?): (start, step) = (low, (high - low) / (count + 1))
            case let (low?, nil): (start, step) = (low, 1)
            case let (nil, high?): (start, step) = (high - count - 1, 1)
            case (nil, nil): (start, step) = (0, 1)
            }
            // No room left between two neighbors: number the whole folder again.
            if step < 1e-9 { return result.indices.map { Double($0 + 1) } }
            for offset in index..<end { result[offset] = start + step * Double(offset - index + 1) }
            index = end
        }
        return result
    }

    // MARK: - Joining two collections

    /// Drops copies when two devices that both had bookmarks sync for the first time: a bookmark
    /// or folder only this device has, next to one from the cloud that is the same.
    static func withoutCopies(_ nodes: [BookmarkNode], isLocal: (BookmarkNode.ID) -> Bool) -> [BookmarkNode] {
        var result = nodes.filter { !isLocal($0.id) }
        let order = Dictionary(uniqueKeysWithValues: nodes.enumerated().map { ($1.id, $0) })
        for node in nodes where isLocal(node.id) {
            if let children = node.children {
                if let index = result.firstIndex(where: { $0.isFolder && $0.title == node.title }) {
                    result[index].children! += children
                    continue
                }
            } else if result.contains(where: { $0.url == node.url && $0.url != nil }) {
                continue
            }
            result.append(node)
        }
        result.sort { order[$0.id]! < order[$1.id]! }
        for index in result.indices {
            if let children = result[index].children { result[index].children = withoutCopies(children, isLocal: isLocal) }
        }
        return result
    }
}
