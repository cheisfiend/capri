import XCTest

final class AddressResolverTests: XCTestCase {

    override func setUp() {
        AddressResolver.searchTemplate = "https://search.example/?q=%@"
    }

    private func resolve(_ input: String) -> String? { AddressResolver.url(for: input)?.absoluteString }

    func testAddresses() {
        let expected = [
            "apple.com": "https://apple.com",
            "  apple.com/mac?x=1#y ": "https://apple.com/mac?x=1#y",
            "HTTP://apple.com": "HTTP://apple.com",
            "localhost:3000/admin": "http://localhost:3000/admin",
            "192.168.1.1": "http://192.168.1.1",
            "8.8.8.8": "https://8.8.8.8",
            "10.example.com": "https://10.example.com",
            "[::1]:3000": "http://[::1]:3000",
            "[2606:4700::1111]": "https://[2606:4700::1111]",
            "xn--e1afmkfd.xn--p1ai": "https://xn--e1afmkfd.xn--p1ai",
            "capri.travel": "https://capri.travel",
            "nas.lan:8080/files": "https://nas.lan:8080/files",
            "about:blank": "about:blank",
            "data:text/html,hi": "data:text/html,hi",
            "mailto:a@example.com": "mailto:a@example.com",
        ]
        for (input, url) in expected { XCTAssertEqual(resolve(input), url, input) }
    }

    func testSearches() {
        for input in [
            "swift", "what is apple.com", "3.14", "999.1.1.1", "1.2.3", "a..b", "me@example.com",
            "about: the author", "about:", "data: a definition", "file: not found", "http:", "https://",
            "config.yaml", "notes.txt", "Package.swift", "index.html", "photo.jpeg", "e.g", "xn--nope.xn--nope",
            "error:404", "foo.com:abc", "[nope]", "javascript:alert(1)",
        ] {
            XCTAssertEqual(AddressResolver.url(for: input)?.host, "search.example", input)
        }
        XCTAssertNil(AddressResolver.url(for: "  \n"))
    }

    func testNamesThatCouldBeFiles() {
        for name in ["README.md", "setup.py", " run.sh "] {
            XCTAssertNotNil(AddressResolver.address(for: name), name)
            XCTAssertTrue(AddressResolver.couldBeFileName(name), name)
        }
        for name in ["apple.com", "notes.txt", "https://setup.py", "setup.py/docs", "setup.py:80", ""] {
            XCTAssertFalse(AddressResolver.couldBeFileName(name), name)
        }
    }

    func testSearchTextIsEncoded() {
        XCTAssertEqual(resolve("c++ & c# 100%?"), "https://search.example/?q=c%2B%2B%20%26%20c%23%20100%25%3F")
    }

    func testLocalAddresses() {
        for host in ["localhost", "app.localhost", "nas.local", "127.0.0.1", "10.0.0.5", "172.16.0.4",
                     "172.31.255.1", "192.168.0.1", "169.254.3.3", "[::1]", "[fe80::1]", "[fd00::1]",
                     "[::ffff:192.168.0.1]"] {
            XCTAssertTrue(AddressResolver.isLocalAddress(URL(string: "http://\(host):80/")!), host)
        }
        for host in ["10.example.com", "127.example.com", "192.168.example.com", "172.32.0.1", "11.0.0.1",
                     "localhost.example.com", "example.com", "[2606:4700::1111]"] {
            XCTAssertFalse(AddressResolver.isLocalAddress(URL(string: "http://\(host)/")!), host)
        }
    }

    func testDisplay() {
        let expected = [
            "https://www.apple.com/": "apple.com", "https://apple.com/mac/": "apple.com/mac",
            "http://localhost:3000/a": "localhost:3000/a", "http://[::1]:3000/": "[::1]:3000",
            "about:blank": "about:blank",
        ]
        for (url, text) in expected { XCTAssertEqual(AddressResolver.displayString(for: URL(string: url)), text) }
        XCTAssertEqual(AddressResolver.displayString(for: nil), "")
    }
}
