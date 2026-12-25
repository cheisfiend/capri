import Foundation

/// Turns filter lists in Adblock Plus syntax, such as EasyList, into the JSON WebKit compiles
/// into content rule lists.
///
/// WebKit's rules can do less than the syntax can say. A filter that doesn't fit is left out, or
/// made to block less, never more: a missed ad is a smaller problem than a broken page.
struct FilterListConverter {

    /// The rules of one or more filter lists, each already written as JSON.
    private(set) var blocking: [String] = []
    private var popups: [String] = []
    private(set) var exceptions: [String] = []

    private var genericSelectors: [String] = []
    private var siteSelectors: [(domains: DomainList, selector: String)] = []
    private var selectorExceptions: [String: Set<String>] = [:]
    private var pagesWithoutGenericHiding: [String] = []
    private var pagesWithoutHiding: [String] = []

    /// Filters that have no counterpart in WebKit.
    private(set) var skipped = 0

    init(_ text: String) {
        // Swift strings from files can be bridged and slow to walk; this makes them native.
        var text = text
        text.makeContiguousUTF8()
        for line in text.split(whereSeparator: \.isNewline) { add(line) }
    }

    // MARK: - Reading filters

    private mutating func add(_ line: Substring) {
        guard let first = line.utf8.first, first != UInt8(ascii: "!"), first != UInt8(ascii: "[") else { return }
        if line.utf8.contains(UInt8(ascii: "#")), let mark = Self.hidingMark(in: line) {
            addHiding(domains: line[..<mark.range.lowerBound], selector: line[mark.range.upperBound...], kind: mark.kind)
        } else {
            addNetwork(line)
        }
    }

    private enum HidingKind { case hide, show, unsupported }

    /// Finds `##`, `#@#`, `#?#` or `#$#`, which separate sites from what to hide on them.
    private static func hidingMark(in line: Substring) -> (range: Range<Substring.Index>, kind: HidingKind)? {
        let bytes = line.utf8
        let hash = UInt8(ascii: "#")
        var index = bytes.startIndex
        while let start = bytes[index...].firstIndex(of: hash) {
            let next = bytes.index(after: start)
            guard next < bytes.endIndex else { return nil }
            if bytes[next] == hash { return (start..<bytes.index(after: next), .hide) }
            var end = next
            while end < bytes.endIndex, "@?$%".utf8.contains(bytes[end]) { end = bytes.index(after: end) }
            if end > next, end < bytes.endIndex, bytes[end] == hash {
                let kind: HidingKind = line[next..<end] == "@" ? .show : .unsupported
                return (start..<bytes.index(after: end), kind)
            }
            index = next
        }
        return nil
    }

    // MARK: - Hiding elements

    private mutating func addHiding(domains: Substring, selector: Substring, kind: HidingKind) {
        guard kind != .unsupported, Self.isPlainSelector(selector),
              let domains = DomainList(domains, separator: ",") else { return skipped += 1 }
        let selector = String(selector)
        if kind == .show {
            selectorExceptions[selector, default: []].formUnion(domains.included)
        } else if domains.isEmpty {
            genericSelectors.append(selector)
        } else {
            siteSelectors.append((domains, selector))
        }
    }

    /// Whether a selector is CSS, without the additions of other blockers.
    private static func isPlainSelector(_ selector: Substring) -> Bool {
        guard let first = selector.utf8.first, first != UInt8(ascii: "+"), first != UInt8(ascii: "^") else { return false }
        guard selector.utf8.contains(UInt8(ascii: ":")) else { return true }
        return ![":-abp-", ":contains(", ":has-text(", ":style(", ":remove(", ":matches-", ":xpath(", ":upward(",
                 ":min-text-length(", ":watch-attr(", ":nth-ancestor("].contains { selector.contains($0) }
    }

    /// Whether a selector is a class or an id and so surely valid. Others stay on their own, since
    /// WebKit drops a whole rule when any part of it is invalid.
    private static func isSimple(_ selector: String) -> Bool {
        guard let first = selector.utf8.first, first == UInt8(ascii: "#") || first == UInt8(ascii: ".") else { return false }
        let name = selector.utf8.dropFirst()
        guard let start = name.first, Self.isLetter(start) || start == UInt8(ascii: "_") else { return false }
        return name.allSatisfy { isLetter($0) || isDigit($0) || $0 == UInt8(ascii: "-") || $0 == UInt8(ascii: "_") }
    }

    /// The rules that hide what blocked ads leave behind, or nothing if the lists have none.
    func hidingRules() -> [String] {
        var rules: [String] = []
        var simple: [String] = []
        func flush() {
            guard !simple.isEmpty else { return }
            rules.append(Self.hide(simple.joined(separator: ",")))
            simple.removeAll(keepingCapacity: true)
        }
        for selector in genericSelectors {
            if let shownOn = selectorExceptions[selector] {
                // An exception for every site switches the filter off.
                if !shownOn.isEmpty { rules.append(Self.hide(selector, DomainList(excluded: shownOn.sorted()))) }
            } else if Self.isSimple(selector) {
                simple.append(selector)
                if simple.count == 200 { flush() }
            } else {
                rules.append(Self.hide(selector))
            }
        }
        flush()
        rules += Self.ignoring(pages: pagesWithoutGenericHiding)
        for (domains, selector) in siteSelectors {
            let shownOn = selectorExceptions[selector] ?? []
            let domains = domains.removing(shownOn)
            if !domains.isEmpty { rules.append(Self.hide(selector, domains)) }
        }
        return rules + Self.ignoring(pages: pagesWithoutHiding)
    }

    private static func hide(_ selector: String, _ domains: DomainList = DomainList()) -> String {
        "{\"trigger\":{\"url-filter\":\".*\"\(domains.json)},\"action\":{\"type\":\"css-display-none\",\"selector\":\(quoted(selector))}}"
    }

    /// A rule that undoes the ones before it on pages of the given sites.
    private static func ignoring(pages: [String]) -> [String] {
        guard !pages.isEmpty else { return [] }
        return ["{\"trigger\":{\"url-filter\":\".*\"\(DomainList(included: pages).json)},\"action\":{\"type\":\"ignore-previous-rules\"}}"]
    }

    // MARK: - Blocking requests

    private mutating func addNetwork(_ line: Substring) {
        var pattern = line
        let isException = pattern.hasPrefix("@@")
        if isException { pattern = pattern.dropFirst(2) }

        var options = Options()
        if let dollar = Self.optionsStart(in: pattern) {
            guard options.read(pattern[pattern.index(after: dollar)...]) else { return skipped += 1 }
            pattern = pattern[..<dollar]
        }

        if !isException { options.allowsPage = false }
        if options.isForPage {
            // `@@||example.com^$generichide` and the like, about pages rather than requests.
            guard isException, let site = Self.site(of: pattern) else { return skipped += 1 }
            if options.allowsPage { exceptions += Self.ignoring(pages: [site]) }
            if options.allowsPage || options.allowsHidden {
                pagesWithoutHiding.append(site)
            } else {
                pagesWithoutGenericHiding.append(site)
            }
            return
        }

        // WebKit can't both include and exclude sites. Leaving out the exclusions makes an
        // exception wider, which is safe, but would make a filter block too much.
        if !options.domains.included.isEmpty, !options.domains.excluded.isEmpty {
            guard isException else { return skipped += 1 }
            options.domains.excluded = []
        }
        guard let filter = Self.urlFilter(for: pattern) else { return skipped += 1 }

        var trigger = "{\"url-filter\":\(Self.quoted(filter))"
        if options.matchesCase { trigger += ",\"url-filter-is-case-sensitive\":true" }
        if let loadType = options.loadType { trigger += ",\"load-type\":[\"\(loadType)\"]" }
        if let types = options.resourceTypes {
            guard !types.isEmpty else { return skipped += 1 }
            trigger += ",\"resource-type\":[\(types.map { "\"\($0)\"" }.joined(separator: ","))]"
        }
        trigger += options.domains.json + "}"
        let rule = "{\"trigger\":\(trigger),\"action\":{\"type\":\"\(isException ? "ignore-previous-rules" : "block")\"}}"
        if isException {
            exceptions.append(rule)
        } else if options.types == ["popup"] {
            popups.append(rule)
        } else {
            blocking.append(rule)
        }
    }

    /// Where a filter's options start: the last `$` that isn't part of the address.
    private static func optionsStart(in pattern: Substring) -> Substring.Index? {
        guard let dollar = pattern.utf8.lastIndex(of: UInt8(ascii: "$")) else { return nil }
        guard let next = pattern[pattern.index(after: dollar)...].utf8.first else { return nil }
        return isLetter(next) || isDigit(next) || next == UInt8(ascii: "~") ? dollar : nil
    }

    /// The site a filter covers entirely, for `||example.com^`.
    private static func site(of pattern: Substring) -> String? {
        guard pattern.hasPrefix("||") else { return nil }
        var name = pattern.dropFirst(2)
        if name.hasSuffix("^") { name = name.dropLast() }
        return DomainList.normalized(name)
    }

    private struct Options {
        /// Resource types in Adblock Plus terms, or nil for all of them.
        var types: Set<Substring>?
        var excludedTypes: Set<Substring> = []
        var loadType: String?
        var domains = DomainList()
        var matchesCase = false
        var allowsPage = false, allowsHidden = false, allowsGenericHidden = false

        var isForPage: Bool { allowsPage || allowsHidden || allowsGenericHidden }

        private static let webKitTypes: [Substring: [String]] = [
            "script": ["script"], "image": ["image", "svg-document"], "stylesheet": ["style-sheet"], "font": ["font"],
            "media": ["media"], "xmlhttprequest": ["fetch"], "websocket": ["websocket"], "ping": ["ping"],
            "other": ["other"], "subdocument": ["document"], "popup": ["popup"], "object": [],
        ]

        var resourceTypes: [String]? {
            if let types { return types.flatMap { Self.webKitTypes[$0] ?? [] }.sorted() }
            guard !excludedTypes.isEmpty else { return nil }
            return Self.webKitTypes.filter { $0.key != "popup" && !excludedTypes.contains($0.key) }.flatMap(\.value).sorted()
        }

        /// Returns false when the filter needs something WebKit can't do.
        mutating func read(_ text: Substring) -> Bool {
            for option in text.split(separator: ",") {
                let isExcluded = option.hasPrefix("~")
                let name = isExcluded ? option.dropFirst() : option
                switch name {
                case "third-party", "3p": loadType = isExcluded ? "first-party" : "third-party"
                case "first-party", "1p": loadType = isExcluded ? "third-party" : "first-party"
                case "match-case": matchesCase = true
                case "important": break
                // Allows everything on a page. A filter that blocks a site this way blocks what
                // pages load from it: Capri never blocks a page the user opens.
                case "document", "doc", "all": allowsPage = !isExcluded
                case "elemhide", "ehide": allowsHidden = true
                case "generichide", "ghide": allowsGenericHidden = true
                case _ where Self.webKitTypes[name] != nil:
                    if isExcluded { excludedTypes.insert(name) } else { types = (types ?? []).union([name]) }
                case _ where name.hasPrefix("domain=") && !isExcluded:
                    guard let list = DomainList(name.dropFirst(7), separator: "|") else { return false }
                    domains = list
                default: return false
                }
            }
            return true
        }
    }

    // MARK: - Patterns

    /// Writes a filter's address pattern as one of WebKit's regular expressions, which have no
    /// alternation, lookahead or named classes. Returns nil when it can't be.
    static func urlFilter(for pattern: Substring) -> String? {
        var bytes = Array(pattern.utf8)
        let slash = UInt8(ascii: "/"), star = UInt8(ascii: "*"), bar = UInt8(ascii: "|"), caret = UInt8(ascii: "^")
        // `/…/` is a regular expression of the list's own, which may use what WebKit lacks.
        if bytes.count > 2, bytes.first == slash, bytes.last == slash,
           bytes.contains(where: { "\\[]()+?{}".utf8.contains($0) }) { return nil }
        guard bytes.allSatisfy({ $0 > 0x20 && $0 < 0x7f }) else { return nil }

        var result: [UInt8] = []
        if bytes.starts(with: [bar, bar]) {
            bytes.removeFirst(2)
            result += "^[^:]+://+([^:/]+\\.)?".utf8
        } else if bytes.first == bar {
            bytes.removeFirst()
            result.append(caret)
        }
        let endsThere = bytes.last == bar
        if endsThere { bytes.removeLast() }
        // Leading and trailing stars say what a filter without them already means.
        if result.isEmpty { bytes = Array(bytes.drop { $0 == star }) }
        if !endsThere { while bytes.last == star { bytes.removeLast() } }
        guard bytes.count > 1 else { return nil }

        let isHost = !result.isEmpty && !bytes.dropLast().contains { !isLetter($0) && !isDigit($0) && $0 != UInt8(ascii: ".") && $0 != UInt8(ascii: "-") }
        for (index, byte) in bytes.enumerated() {
            switch byte {
            case star: result += ".*".utf8
            case caret where index == bytes.count - 1:
                // A separator or the end of the address. After a host there is always one.
                result += (isHost ? "[:/]" : "([^a-zA-Z0-9_.%-].*)?$").utf8
            case caret: result += "[^a-zA-Z0-9_.%-]".utf8
            case _ where isLetter(byte) || isDigit(byte): result.append(byte)
            case _ where "\\.+?$|(){}[]".utf8.contains(byte): result += [UInt8(ascii: "\\"), byte]
            default: result.append(byte)
            }
        }
        if endsThere { result.append(UInt8(ascii: "$")) }
        return String(decoding: result, as: UTF8.self)
    }

    static func isLetter(_ byte: UInt8) -> Bool { (byte | 0x20) >= 0x61 && (byte | 0x20) <= 0x7a }
    static func isDigit(_ byte: UInt8) -> Bool { byte >= 0x30 && byte <= 0x39 }

    static func quoted(_ string: String) -> String {
        var result: [UInt8] = [UInt8(ascii: "\"")]
        for byte in string.utf8 {
            switch byte {
            case UInt8(ascii: "\""), UInt8(ascii: "\\"): result += [UInt8(ascii: "\\"), byte]
            case 0..<0x20: result += String(format: "\\u%04x", byte).utf8
            default: result.append(byte)
            }
        }
        result.append(UInt8(ascii: "\""))
        return String(decoding: result, as: UTF8.self)
    }

    // MARK: - Writing lists

    /// The blocking rules as JSON, in as many lists as it takes to keep each under `limit` rules.
    /// Every list gets all the exceptions, which only reach rules in their own list.
    func blockingLists(exceptions: [String], limit: Int) -> [String] {
        guard !blocking.isEmpty || !popups.isEmpty else { return [] }
        // Filters without a type don't cover pages and pop-ups, but WebKit's rules would.
        let ignoringPages = """
        {"trigger":{"url-filter":".*","resource-type":["document"],"load-context":["top-frame"]},"action":{"type":"ignore-previous-rules"}},\
        {"trigger":{"url-filter":".*","resource-type":["popup"]},"action":{"type":"ignore-previous-rules"}}
        """
        let size = max(limit - exceptions.count - popups.count - 2, 1)
        return stride(from: 0, to: max(blocking.count, 1), by: size).map { start in
            let rules = blocking[start..<min(start + size, blocking.count)]
            return Self.json(rules + [ignoringPages] + (start == 0 ? popups : []) + exceptions)
        }
    }

    static func json(_ rules: some Sequence<String>) -> String { "[" + rules.joined(separator: ",\n") + "]" }
}

/// The sites a filter works on, or doesn't.
struct DomainList: Equatable {
    var included: [String] = []
    var excluded: [String] = []

    var isEmpty: Bool { included.isEmpty && excluded.isEmpty }

    init(included: [String] = [], excluded: [String] = []) {
        self.included = included
        self.excluded = excluded
    }

    /// Reads `example.com,~shop.example.com`. Returns nil when the filter is for some sites but
    /// none can be used, or when hiding would need both kinds.
    init?(_ text: Substring, separator: Character) {
        guard !text.isEmpty else { return }
        for name in text.split(separator: separator) {
            if name.hasPrefix("~") {
                // A site that can't be excluded would be blocked by mistake.
                guard let domain = Self.normalized(name.dropFirst()) else { return nil }
                excluded.append(domain)
            } else if let domain = Self.normalized(name) {
                included.append(domain)
            }
        }
        if isEmpty { return nil }
        if separator == ",", !included.isEmpty, !excluded.isEmpty { return nil }
    }

    /// A host in the form WebKit accepts, or nil for one like `example.*`.
    static func normalized(_ name: Substring) -> String? {
        guard !name.isEmpty, name.utf8.allSatisfy({
            FilterListConverter.isLetter($0) || FilterListConverter.isDigit($0) || $0 == UInt8(ascii: ".") || $0 == UInt8(ascii: "-")
        }) else { return nil }
        return name.lowercased()
    }

    /// The same list without the sites an exception names.
    func removing(_ sites: Set<String>) -> DomainList {
        guard !sites.isEmpty else { return self }
        if included.isEmpty { return DomainList(excluded: excluded + sites.sorted()) }
        return DomainList(included: included.filter { !sites.contains($0) })
    }

    /// The condition as it goes in a rule's trigger. The star makes subdomains count too.
    var json: String {
        let (key, names) = included.isEmpty ? ("unless-domain", excluded) : ("if-domain", included)
        return names.isEmpty ? "" : ",\"\(key)\":[\(names.map { "\"*\($0)\"" }.joined(separator: ","))]"
    }
}
