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
    func testInboxButtonStaysCentered() async throws {
        let options = Rules(feed: false, reels: true, explore: true, mono: false)
        let web = WKWebView(frame: CGRect(x: 0, y: 0, width: 392, height: 852),
                            configuration: try options.configuration())
        web.loadHTMLString("""
            <meta name="viewport" content="width=device-width, initial-scale=1">
            <style>
                body { margin: 0 }
                nav { display:flex; position:fixed; bottom:0; width:100%; height:48px }
                nav>div { flex:1; display:flex; align-items:center; justify-content:center }
                nav a { display:grid; place-items:center; width:44px; height:44px }
                .inbox { transform:translateX(42px); position:relative }
                .inbox b { position:absolute; top:0; right:0 }
            </style>
            <header><a href="/direct/inbox/">Messages</a></header>
            <nav>
                <div><a href="/">Home</a></div>
                <a href="/reels/">Reels</a>
                <div><a class="inbox" href="/direct/inbox/"><svg width="24" height="24"></svg><b>1</b></a></div>
                <a href="/explore/">Explore</a>
                <div><a href="/me/">Profile</a></div>
            </nav>
            """, baseURL: URL(string: "https://www.instagram.com/"))
        for _ in 0..<100 where web.isLoading { try await Task.sleep(for: .milliseconds(50)) }
        for width in [392, 320, 430] {
            web.frame.size.width = CGFloat(width)
            if width == 320 {
                _ = try await web.evaluateJavaScript("""
                    const nav = document.querySelector('nav');
                    const replacement = nav.cloneNode(true);
                    replacement.querySelector('div:nth-of-type(2)').innerHTML =
                        '<div class="inbox" style="width:44px;overflow:hidden;transform:translateX(-22px)">' +
                        '<button style="width:44px;padding:0"><svg aria-label="Messages" width="24" height="24"></svg></button><b>1</b></div>';
                    nav.replaceWith(replacement);
                    """)
            }
            try await Task.sleep(for: .milliseconds(650))
            let positions = try await web.evaluateJavaScript("""
                (() => {
                    const icon = document.querySelector('nav svg').getBoundingClientRect();
                    const x = innerWidth / 2;
                    const hit = document.elementFromPoint(x, icon.y + icon.height / 2);
                    return [icon.x + icon.width / 2 - x, hit.closest('a.inbox, .inbox button') ? 1 : 0,
                            document.querySelector('header a').getBoundingClientRect().x];
                })()
                """) as? [Double]
            let values = try XCTUnwrap(positions)
            XCTAssertEqual(values[0], 0, accuracy: 0.5, "Direct offset at width \\(width)")
            XCTAssertEqual(values[1], 1, "The center must open Direct")
            XCTAssertEqual(values[2], 0, "Other inbox links must stay put")
        }
    }

    @MainActor
    func testPostPickerAcceptsVideoWithoutChangingOtherPickers() async throws {
        for autoplay in [false, true] {
            var options = rules
            options.autoplay = autoplay
            let web = WKWebView(frame: .zero, configuration: try options.configuration())
            web.loadHTMLString("<main></main>", baseURL: URL(string: "https://www.instagram.com/"))
            for _ in 0..<100 where web.isLoading { try await Task.sleep(for: .milliseconds(50)) }
            let result = try await web.evaluateJavaScript("""
                (() => {
                    function pick(path, accept = 'image/*', name = '') {
                        history.replaceState({}, '', path);
                        const input = document.createElement('input');
                        input.type = 'file';
                        input.name = name;
                        input.accept = accept;
                        input.onclick = event => event.preventDefault();
                        if (path === '/') {
                            document.body.append(input);
                            input.dispatchEvent(new MouseEvent('click', {cancelable: true}));
                        } else {
                            input.click();
                        }
                        return input.accept;
                    }
                    return [pick('/'), pick('/create/select/', '.jpg,image/png'),
                            pick('/?variant=following'), pick('/', 'image/*,video/mp4'),
                            pick('/direct/inbox/'), pick('/accounts/edit/'), pick('/', 'image/*', 'avatar')];
                })()
                """) as? [String]
            XCTAssertEqual(result, ["image/*,video/*", ".jpg,image/png,video/*", "image/*,video/*",
                                    "image/*,video/mp4", "image/*", "image/*", "image/*"])
        }
    }

    @MainActor
    func testWebKitFiltersAndLoginExclusion() async throws {
        let web = WKWebView(frame: .zero, configuration: try rules.configuration())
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

    func testPauseExpiresButPermanentFilterDoesNot() {
        let until = Date()
        XCTAssertEqual(Recommendations.pause.effective(until: until, now: until.addingTimeInterval(-1)), .pause)
        XCTAssertEqual(Recommendations.pause.effective(until: until, now: until), .show)
        XCTAssertEqual(Recommendations.hide.effective(until: until, now: until), .hide)
    }

    @MainActor
    func testAutoplayAndFeedPreferences() throws {
        var options = rules
        XCTAssertTrue(try options.configuration().mediaTypesRequiringUserActionForPlayback.contains(.video))
        XCTAssertEqual(options.feedPath, "/?variant=following")
        options.autoplay = true
        options.recommendations = true
        let config = try options.configuration()
        XCTAssertFalse(config.mediaTypesRequiringUserActionForPlayback.contains(.video))
        XCTAssertTrue(config.allowsInlineMediaPlayback)
        XCTAssertEqual(options.feedPath, "/")
    }

    @MainActor
    func testSiteCannotGrantPlaybackByClickingAnotherPlayer() async throws {
        for autoplay in [false, true] {
            let options = Rules(feed: false, reels: true, explore: true, mono: false, autoplay: autoplay)
            let web = WKWebView(frame: .zero, configuration: try options.configuration())
            web.loadHTMLString("""
                <article><video muted playsinline></video></article>
                <article><video muted playsinline></video></article>
                """, baseURL: URL(string: "https://www.instagram.com/?variant=following"))
            try await expectVisible([true, true], in: web)
            let result = try await web.callAsyncJavaScript("""
                const [first, next] = document.querySelectorAll('video');
                first.click();
                next.click();
                // A missing source keeps the native promise pending. The feed
                // guard must reject before any work reaches the media decoder.
                return await Promise.race([
                    next.play().then(() => 'playing', error => error.name),
                    new Promise(resolve => setTimeout(() => resolve('pending'), 200))
                ]);
                """, arguments: [:], in: nil, contentWorld: .page) as? String
            if autoplay {
                XCTAssertNotEqual(result, "NotAllowedError")
            } else {
                XCTAssertEqual(result, "NotAllowedError")
            }
        }
    }

    @MainActor
    func testFeedFilteringAndRecycledCards() async throws {
        let options = Rules(feed: false, reels: false, explore: false, mono: false)
        let web = WKWebView(frame: .zero, configuration: try options.configuration())
        web.loadHTMLString("""
            <main>
              <article><header><span>Friends</span></header><p>Реклама</p></article>
              <article><header><span>Spon<span>sored</span></span></header></article>
              <article><span>Реклама</span><video></video></article>
              <article><header><span>Suggested for you</span></header></article>
              <article><video></video><span>Sponsored</span></article>
              <div role="article"><div aria-label="Рекомендации для вас"></div></div>
            </main>
            """, baseURL: URL(string: "https://www.instagram.com/?variant=following"))
        try await expectVisible([true, false, false, false, true, false], in: web)
        _ = try await web.evaluateJavaScript("""
            document.querySelectorAll('article')[1].querySelector('span').textContent = 'Friend';
            document.querySelector('main').insertAdjacentHTML('beforeend', '<article><header><span>Реклама</span></header></article>');
            """)
        try await expectVisible([true, true, false, false, true, false, false], in: web)
        _ = try await web.evaluateJavaScript("history.pushState({}, '', '/direct/inbox/')")
        try await expectVisible(Array(repeating: true, count: 7), in: web)
    }

    @MainActor
    func testIndependentFilters() async throws {
        for (ads, recommendations) in [(true, true), (false, false), (false, true)] {
            let options = Rules(feed: false, reels: false, explore: false, mono: false,
                                hideAds: ads, recommendations: recommendations)
            let web = WKWebView(frame: .zero, configuration: try options.configuration())
            web.loadHTMLString("""
                <article><header><span>Реклама</span></header></article>
                <article><header><span>Suggested for you</span></header></article>
                """, baseURL: URL(string: "https://www.instagram.com/"))
            try await expectVisible([!ads, recommendations], in: web)
        }
    }

    @MainActor
    private func expectVisible(_ expected: [Bool], in web: WKWebView,
                               file: StaticString = #filePath, line: UInt = #line) async throws {
        let query = "Array.from(document.querySelectorAll('article,[role=article]'), e => getComputedStyle(e).display !== 'none')"
        var actual: [Bool]?
        for _ in 0..<80 {
            try await Task.sleep(for: .milliseconds(50))
            if web.isLoading { continue }
            actual = try await web.evaluateJavaScript(query) as? [Bool]
            if actual == expected { return }
        }
        XCTAssertEqual(actual, expected, file: file, line: line)
    }
}
