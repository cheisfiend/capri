import XCTest

final class FilterListConverterTests: XCTestCase {

    private func filter(_ pattern: String) -> String? { FilterListConverter.urlFilter(for: Substring(pattern)) }

    private func matches(_ pattern: String, _ url: String) throws -> Bool {
        let expression = try NSRegularExpression(pattern: XCTUnwrap(filter(pattern)), options: .caseInsensitive)
        return expression.firstMatch(in: url, range: NSRange(url.startIndex..., in: url)) != nil
    }

    private func rules(_ json: [String]) throws -> [(trigger: [String: Any], action: [String: String])] {
        try json.map {
            let rule = try XCTUnwrap(JSONSerialization.jsonObject(with: Data($0.utf8)) as? [String: Any])
            return try (XCTUnwrap(rule["trigger"] as? [String: Any]), XCTUnwrap(rule["action"] as? [String: String]))
        }
    }

    func testAddressPatterns() throws {
        XCTAssertTrue(try matches("||ads.example^", "https://ads.example/x"))
        XCTAssertTrue(try matches("||ads.example^", "https://www.ads.example:443/x"))
        XCTAssertFalse(try matches("||ads.example^", "https://notads.example/x"))
        XCTAssertFalse(try matches("||ads.example^", "https://ads.example.com/x"))
        XCTAssertFalse(try matches("||ads.example^", "https://a.com/?u=https://ads.example/"))
        XCTAssertTrue(try matches("/banner/*/img^", "https://a.com/banner/foo/img"))
        XCTAssertTrue(try matches("/banner/*/img^", "https://a.com/banner/foo/img?x=1"))
        XCTAssertFalse(try matches("/banner/*/img^", "https://a.com/banner/foo/imgs"))
        XCTAssertTrue(try matches("|https://a.com/ad.js|", "https://a.com/ad.js"))
        XCTAssertFalse(try matches("|https://a.com/ad.js|", "https://a.com/ad.js?1"))
        XCTAssertTrue(try matches("ad.php?id=", "https://a.com/ad.php?id=3"))
        XCTAssertFalse(try matches("ad.php?id=", "https://a.com/adxphpid="))
        XCTAssertNil(filter(#"/ads[0-9]+\.js/"#), "Regular expressions are left out")
        XCTAssertNil(filter("*"), "A filter for everything can't be meant")
    }

    func testOptions() throws {
        let list = FilterListConverter("""
        [Adblock Plus 2.0]
        ! A comment
        ||a.example^$third-party,script,domain=x.com|y.com
        ||b.example^$~image,~third-party
        ||c.example^$popup
        ||d.example^$document
        ||e.example^$csp=script-src
        ||f.example^$domain=x.com|~sub.x.com
        ||g.example^$domain=~x.com
        ||h.example^$domain=google.*
        """)
        let rules = try rules(list.blocking)
        XCTAssertEqual(rules.count, 4)
        XCTAssertEqual(list.skipped, 3, "Filters WebKit can't follow are left out")
        XCTAssertEqual(rules[0].trigger["load-type"] as? [String], ["third-party"])
        XCTAssertEqual(rules[0].trigger["resource-type"] as? [String], ["script"])
        XCTAssertEqual(rules[0].trigger["if-domain"] as? [String], ["*x.com", "*y.com"])
        XCTAssertEqual(rules[1].trigger["load-type"] as? [String], ["first-party"])
        let types = try XCTUnwrap(rules[1].trigger["resource-type"] as? [String])
        XCTAssertTrue(types.contains("script") && !types.contains("image") && !types.contains("popup"))
        XCTAssertEqual(rules[3].trigger["unless-domain"] as? [String], ["*x.com"])
        XCTAssertTrue(list.blockingLists(exceptions: [], limit: 100)[0].contains("c\\\\.example"), "Pop-ups are blocked too")
    }

    func testHidingAndItsExceptions() throws {
        let list = FilterListConverter("""
        ##.ad-box
        ##.banner
        ##div[data-ad="1"]
        a.com#@#.banner
        a.com,b.com##.promo
        b.com#@#.promo
        a.com#?#.x:-abp-contains(ad)
        a.com##.y:contains(ad)
        a.com##+js(foo)
        @@||c.com^$generichide
        @@||d.com^$elemhide
        """)
        let rules = try rules(list.hidingRules())
        XCTAssertEqual(rules.map { $0.action["selector"] ?? "-" }, [".banner", #"div[data-ad="1"]"#, ".ad-box", "-", ".promo", "-"])
        XCTAssertEqual(rules[0].trigger["unless-domain"] as? [String], ["*a.com"])
        XCTAssertEqual(rules[3].trigger["if-domain"] as? [String], ["*c.com"])
        XCTAssertEqual(rules[4].trigger["if-domain"] as? [String], ["*a.com"])
        XCTAssertEqual(rules[5].trigger["if-domain"] as? [String], ["*d.com"], "Comes last, so it undoes every rule")
    }

    func testListsStayUnderTheLimitAndEachHasTheExceptions() throws {
        let text = (0..<250).map { "||ad\($0).example^" }.joined(separator: "\n") + "\n||pop.example^$popup\n@@||good.example^\n"
        let list = FilterListConverter(text)
        let lists = try list.blockingLists(exceptions: list.exceptions, limit: 100).map {
            try XCTUnwrap(JSONSerialization.jsonObject(with: Data($0.utf8)) as? [[String: Any]])
        }
        XCTAssertEqual(lists.count, 3)
        for list in lists {
            XCTAssertLessThanOrEqual(list.count, 100)
            XCTAssertEqual((list.last?["action"] as? [String: String])?["type"], "ignore-previous-rules")
        }
        XCTAssertEqual(lists.joined().filter { ($0["action"] as? [String: String])?["type"] == "block" }.count, 251)
    }
}
