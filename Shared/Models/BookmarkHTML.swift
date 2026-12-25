import Foundation

/// The bookmark file every browser can read and write: the Netscape format, an HTML page with
/// nested lists. It has no real standard, so reading it forgives a lot.
enum BookmarkHTML {

    // MARK: - Writing

    static func export(_ root: BookmarkNode) -> String {
        var lines = [
            "<!DOCTYPE NETSCAPE-Bookmark-file-1>",
            "<!-- This is an automatically generated file.",
            "     It will be read and overwritten.",
            "     DO NOT EDIT! -->",
            "<META HTTP-EQUIV=\"Content-Type\" CONTENT=\"text/html; charset=UTF-8\">",
            "<TITLE>Bookmarks</TITLE>",
            "<H1>Bookmarks</H1>",
            "<DL><p>",
        ]
        func write(_ nodes: [BookmarkNode], indent: String) {
            for node in nodes {
                let added = "ADD_DATE=\"\(Int(node.dateAdded.timeIntervalSince1970))\""
                if let children = node.children {
                    lines.append("\(indent)<DT><H3 \(added)>\(escaped(node.title))</H3>")
                    lines.append("\(indent)<DL><p>")
                    write(children, indent: indent + "    ")
                    lines.append("\(indent)</DL><p>")
                } else if let url = node.url {
                    let tags = node.tags.isEmpty ? "" : " TAGS=\"\(escaped(node.tags.joined(separator: ",")))\""
                    lines.append("\(indent)<DT><A HREF=\"\(escaped(url.absoluteString))\" \(added)\(tags)>\(escaped(node.title))</A>")
                }
            }
        }
        write(root.children ?? [], indent: "    ")
        lines.append("</DL><p>")
        return lines.joined(separator: "\n") + "\n"
    }

    private static func escaped(_ text: String) -> String {
        text.replacingOccurrences(of: "&", with: "&amp;").replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;").replacingOccurrences(of: "\"", with: "&quot;")
    }

    // MARK: - Reading

    struct Imported {
        var nodes: [BookmarkNode] = []
        var bookmarkCount = 0
        /// Bookmarks that aren't web addresses, such as the scripts some people keep as bookmarks.
        var skippedCount = 0
    }

    /// Reads a bookmark file, or returns nil when the text isn't one.
    static func read(_ data: Data) -> Imported? {
        guard let text = String(data: data, encoding: .utf8) ?? String(data: data, encoding: .isoLatin1) else { return nil }
        return read(text)
    }

    static func read(_ text: String) -> Imported? {
        var result = Imported()
        var sawList = false
        /// The folders being read, the outermost first.
        var open: [BookmarkNode] = [.folder("")]
        /// How many folders were open at each list, so a stray `</DL>` can't close the wrong one.
        var lists: [Int] = []
        /// A folder's name comes before the list with its contents.
        var waiting: BookmarkNode?

        func closeFolder() {
            let folder = open.removeLast()
            open[open.count - 1].children!.append(folder)
        }
        func placeWaiting() {
            if let folder = waiting { open[open.count - 1].children!.append(folder) }
            waiting = nil
        }

        var scanner = TagScanner(text)
        while let tag = scanner.next() {
            switch tag.name {
            case "dl":
                sawList = true
                lists.append(open.count)
                // Lists nested deeper than anyone's folders are more likely an attack on the reader.
                if let folder = waiting, open.count < 100 {
                    open.append(folder)
                    waiting = nil
                }
            case "/dl":
                placeWaiting()
                guard let count = lists.popLast() else { continue }
                while open.count > count { closeFolder() }
            case "h3":
                placeWaiting()
                let title = scanner.text(until: "/h3")
                waiting = .folder(title.isEmpty ? "Untitled Folder" : title)
                waiting?.dateAdded = date(tag.attributes["add_date"])
            case "a":
                placeWaiting()
                let title = scanner.text(until: "/a")
                guard let address = tag.attributes["href"] else { continue }
                guard let url = URL(string: address.trimmingCharacters(in: .whitespacesAndNewlines)),
                      let scheme = url.scheme?.lowercased(), ["http", "https"].contains(scheme), url.host != nil else {
                    result.skippedCount += 1
                    continue
                }
                let tags = (tag.attributes["tags"] ?? "").split(separator: ",")
                    .map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
                var node = BookmarkNode.bookmark(title.isEmpty ? AddressResolver.displayString(for: url) : title, url: url, tags: tags)
                node.dateAdded = date(tag.attributes["add_date"])
                open[open.count - 1].children!.append(node)
                result.bookmarkCount += 1
            default: break
            }
        }
        placeWaiting()
        while open.count > 1 { closeFolder() }
        guard sawList || result.bookmarkCount > 0 else { return nil }
        result.nodes = open[0].children ?? []
        return result
    }

    /// Dates are seconds since 1970, though some programs write milliseconds or microseconds.
    private static func date(_ text: String?) -> Date {
        guard var seconds = text.flatMap(Double.init), seconds.isFinite, seconds > 0 else { return .now }
        while seconds > 100_000_000_000 { seconds /= 1_000 }
        return Date(timeIntervalSince1970: seconds.rounded(.down))
    }
}

/// Goes through the tags of an HTML file in order.
private struct TagScanner {
    struct Tag {
        /// Lowercase, with a slash in front for an end tag.
        var name: String
        var attributes: [String: String] = [:]
    }

    private let characters: [UInt8]
    private var index = 0

    init(_ text: String) { characters = Array(text.utf8) }

    mutating func next() -> Tag? {
        while let start = characters[index...].firstIndex(of: UInt8(ascii: "<")) {
            index = start + 1
            if characters[index...].starts(with: "!--".utf8) {
                skip(past: "-->")
                continue
            }
            var name = ""
            while index < characters.count, isNameCharacter(characters[index]) || (name.isEmpty && characters[index] == UInt8(ascii: "/")) {
                name.unicodeScalars.append(Unicode.Scalar(characters[index]))
                index += 1
            }
            guard !name.isEmpty else { continue }
            return Tag(name: name.lowercased(), attributes: readAttributes())
        }
        index = characters.count
        return nil
    }

    /// The text up to an end tag, without any tags inside it.
    mutating func text(until end: String) -> String {
        var result: [UInt8] = []
        while index < characters.count {
            let next = characters[index...].firstIndex(of: UInt8(ascii: "<")) ?? characters.count
            result += characters[index..<next]
            index = next
            guard next < characters.count else { break }
            // An end tag that is missing shouldn't swallow the bookmarks after it.
            let start = index
            guard let tag = self.next() else { break }
            if tag.name == end { break }
            if ["dt", "dl", "/dl", "a", "h3"].contains(tag.name) {
                index = start
                break
            }
        }
        return Self.decoded(String(decoding: result, as: UTF8.self))
            .split(whereSeparator: \.isWhitespace).joined(separator: " ")
    }

    private mutating func readAttributes() -> [String: String] {
        var attributes: [String: String] = [:]
        while index < characters.count, characters[index] != UInt8(ascii: ">") {
            guard isNameCharacter(characters[index]) else {
                index += 1
                continue
            }
            let start = index
            while index < characters.count, isNameCharacter(characters[index]) { index += 1 }
            let name = String(decoding: characters[start..<index], as: UTF8.self).lowercased()
            skipSpaces()
            guard index < characters.count, characters[index] == UInt8(ascii: "=") else { continue }
            index += 1
            skipSpaces()
            guard index < characters.count else { break }
            let quote = characters[index]
            let valueStart: Int
            if quote == UInt8(ascii: "\"") || quote == UInt8(ascii: "'") {
                index += 1
                valueStart = index
                index = characters[index...].firstIndex(of: quote) ?? characters.count
            } else {
                valueStart = index
                while index < characters.count, !isSpace(characters[index]), characters[index] != UInt8(ascii: ">") { index += 1 }
            }
            attributes[name] = Self.decoded(String(decoding: characters[valueStart..<index], as: UTF8.self))
            if index < characters.count, characters[index] == quote { index += 1 }
        }
        if index < characters.count { index += 1 }
        return attributes
    }

    private mutating func skip(past end: String) {
        let end = Array(end.utf8)
        while index < characters.count, !characters[index...].starts(with: end) { index += 1 }
        index = min(index + end.count, characters.count)
    }

    private mutating func skipSpaces() { while index < characters.count, isSpace(characters[index]) { index += 1 } }
    private func isSpace(_ byte: UInt8) -> Bool { byte == 0x20 || (0x09...0x0d).contains(byte) }
    private func isNameCharacter(_ byte: UInt8) -> Bool {
        FilterListConverter.isLetter(byte) || FilterListConverter.isDigit(byte) || byte == UInt8(ascii: "_") || byte == UInt8(ascii: "-")
    }

    private static let entities = ["amp": "&", "lt": "<", "gt": ">", "quot": "\"", "apos": "'", "nbsp": " "]

    /// Replaces `&amp;`, `&#39;`, `&#x27;` and the like. Anything unknown stays as it is.
    static func decoded(_ text: String) -> String {
        guard text.contains("&") else { return text }
        var result = "", rest = text[...]
        while let start = rest.firstIndex(of: "&") {
            result += rest[..<start]
            rest = rest[start...]
            guard let end = rest.prefix(12).firstIndex(of: ";") else {
                result.append(rest.removeFirst())
                continue
            }
            let name = rest[rest.index(after: start)..<end]
            var replacement = entities[name.lowercased()]
            if name.hasPrefix("#") {
                let digits = name.dropFirst()
                let code = digits.lowercased().hasPrefix("x") ? UInt32(digits.dropFirst(), radix: 16) : UInt32(digits)
                replacement = code.flatMap(Unicode.Scalar.init).map { String(Character($0)) }
            }
            if let replacement {
                result += replacement
                rest = rest[rest.index(after: end)...]
            } else {
                result.append(rest.removeFirst())
            }
        }
        return result + rest
    }
}
