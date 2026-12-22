import XCTest
@testable import InputLogic

final class ExternalLinkTests: XCTestCase {
    /// 每行：链接、new URL(link).href、浏览器交给系统的网址（= 表示和 href 一样，\- 表示不打开）
    func testMatchesOriginal() throws {
        try compare(with: "externallink") { row in
            let link = row.text(0)!
            let expectedURL = row[2] == "=" ? row.text(1) : row.text(2)
            let url = ExternalLink.url(for: link)
            let href = url == nil ? nil : WebURL(link)?.href
            let matches = url.map { Array($0.absoluteString.utf16) } == expectedURL && (url == nil || href.map { Array($0.utf16) } == row.text(1))
            return matches ? nil : "\(href ?? "nil") \(url?.absoluteString ?? "nil")"
        }
    }

    func testOnlyWebLinksAreOpened() {
        for link in ["file:///etc/passwd", "javascript:alert(1)", "ftp://example.com", "mailto:a@b.c", "example.com", "", "https://"] {
            XCTAssertNil(ExternalLink.url(for: utf16(link)), link)
        }
    }

    func testNormalizesLikeABrowser() {
        XCTAssertEqual(open("HTTPS://Example.COM:443/a/../b c?q=值#节"), "https://example.com/b%20c?q=%E5%80%BC#%E8%8A%82")
        XCTAssertEqual(open("https:\\\\example.com\\a"), "https://example.com/a")
        XCTAssertEqual(open("http://0x7f.1/"), "http://127.0.0.1/")
        XCTAssertEqual(open("https://例え.jp/"), "https://xn--r8jz45g.jp/")
        XCTAssertEqual(open("https://例え..jp/"), "https://xn--r8jz45g..jp/")
        XCTAssertEqual(open("https://[0:0::1]:8080"), "https://[::1]:8080/")
        XCTAssertEqual(open("https://[1:0:2:3:4:5:6:7]"), "https://[1:0:2:3:4:5:6:7]/")
    }

    /// 浏览器放过、系统的网址类型却不收的主机名
    func testHostsRejectedBySystem() {
        XCTAssertEqual(open("https://*.example.com/"), "https://%2A.example.com/")
        for link in ["https://a\"b.c/", "https://a`b.c/", "https://a{b}.c/"] { XCTAssertNil(open(link), link) }
    }

    func testLengthLimit() {
        let prefix = "https://a.b/"
        XCTAssertNotNil(ExternalLink.url(for: utf16(prefix + String(repeating: "x", count: 4096 - prefix.count))))
        XCTAssertNil(ExternalLink.url(for: utf16(prefix + String(repeating: "x", count: 4097 - prefix.count))))
    }

    private func open(_ link: String) -> String? { ExternalLink.url(for: utf16(link))?.absoluteString }
}
