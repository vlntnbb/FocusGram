import XCTest
import WebKit
@testable import FocusGram

final class RulesTests: XCTestCase {
    let rules = Rules(feed: true, reels: true, explore: false, mono: true)

    func testRoutes() {
        for path in ["/reels/", "/reel/123/", "/REELS"] {
            XCTAssertTrue(rules.blocks(URL(string: "https://www.instagram.com" + path)!))
        }
        for path in ["/explore/", "/direct/inbox/", "/accounts/login/?next=/reels/", "/reelsfan/"] {
            XCTAssertFalse(rules.blocks(URL(string: "https://instagram.com" + path)!))
        }
    }

    @MainActor
    func testWebKitFiltersAndLoginExclusion() async throws {
        let config = WKWebViewConfiguration()
        config.userContentController.addUserScript(WKUserScript(source: try rules.script(),
            injectionTime: .atDocumentStart, forMainFrameOnly: true, in: .defaultClient))
        let web = WKWebView(frame: .zero, configuration: config)
        web.loadHTMLString("""
            <main><article>Post</article><a href="/reels/">Video</a><a href="/explore/">Grid</a></main>
            """, baseURL: URL(string: "https://www.instagram.com/"))
        for _ in 0..<100 where web.isLoading { try await Task.sleep(for: .milliseconds(50)) }
        let query = "Array.from(document.querySelectorAll('article,a'), e => getComputedStyle(e).display)"
        let display = try await web.evaluateJavaScript(query) as? [String]
        XCTAssertEqual(display, ["none", "none", "inline"])
        _ = try await web.evaluateJavaScript("history.pushState({}, '', '/accounts/login/')")
        try await Task.sleep(for: .seconds(1))
        let login = try await web.evaluateJavaScript(query) as? [String]
        XCTAssertEqual(login, ["block", "inline", "inline"])
    }
}
