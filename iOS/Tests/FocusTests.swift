import XCTest
import WebKit
@testable import FocusGram

final class FocusTests: XCTestCase {
    let rules = Rules(feed: false, reels: false, explore: false, mono: false)

    @MainActor
    func testWebKitCompilesDefaultAndCombinedRules() async throws {
        for privacy in [false, true] {
            var active = rules
            active.options.hideSeen = privacy
            active.options.hideTyping = privacy
            active.options.hideRead = privacy
            let list = try await active.blockers()
            XCTAssertNotNil(list)
            let config = try active.configuration()
            config.userContentController.add(try XCTUnwrap(list))
            let web = WKWebView(frame: .zero, configuration: config)
            web.loadHTMLString("<main>ok</main>", baseURL: URL(string: "https://www.instagram.com/"))
            for _ in 0..<100 where web.isLoading { try await Task.sleep(for: .milliseconds(50)) }
            let value = try await web.evaluateJavaScript("document.querySelector('main').textContent")
            XCTAssertEqual(value as? String, "ok")
        }
    }

    func testTimeAcrossMidnightAndRelaunch() throws {
        let suite = UUID().uuidString
        let store = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { store.removePersistentDomain(forName: suite) }
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        let activity = Activity(defaults: store, calendar: calendar)
        let midnight = calendar.startOfDay(for: .now)
        let start = midnight.addingTimeInterval(-12)
        let end = midnight.addingTimeInterval(60)
        let reel = URL(string: "https://www.instagram.com/reels/number_42/?igsh=id")
        activity.start(start)
        activity.record(from: start, to: midnight.addingTimeInterval(5), url: reel, keepHistory: true)
        activity.record(from: midnight.addingTimeInterval(5), to: end, url: reel, keepHistory: true)
        activity.finish(at: end, cooldown: 5)
        let reopened = Activity(defaults: store, calendar: calendar)
        XCTAssertEqual(reopened.usage(start).seconds, 12)
        XCTAssertEqual(reopened.usage(start).count, 1)
        XCTAssertEqual(reopened.usage(end).reels, 60)
        XCTAssertEqual(reopened.remaining(at: end, limit: 1), 0)
        XCTAssertEqual(reopened.remaining(at: end, limit: 0), .infinity)
        var options = Options()
        options.cooldown = 5
        XCTAssertEqual(reopened.wait(at: end.addingTimeInterval(30), options: options), 270)
        XCTAssertEqual(reopened.wait(at: end.addingTimeInterval(360), options: options), 0)
        XCTAssertEqual(reopened.history.map(\.path), ["/reel/number_42/"])
        reopened.clearHistory()
        reopened.record(from: end, to: end.addingTimeInterval(1), url: reel, keepHistory: false)
        XCTAssertTrue(Activity(defaults: store).history.isEmpty)
    }

    func testPrivacyAndNavigation() throws {
        var active = rules
        active.options.direct = true
        active.options.stories = true
        active.options.shop = true
        for path in ["direct/t/4", "stories/name", "shop/"] {
            XCTAssertTrue(active.blocks(URL(string: "https://www.instagram.com/" + path)!))
        }
        XCTAssertFalse(active.blocks(URL(string: "https://www.instagram.com/accounts/login/?next=/direct/")!))
        XCTAssertEqual(active.fallback, active.feedPath)
        let url = URL(string: "https://www.instagram.com/p/34/?igsh=abc&p=a%2Bb&UTM_Source=1#test")!
        XCTAssertEqual(active.shareURL(url), url)
        active.options.cleanLinks = true
        XCTAssertEqual(active.shareURL(url)?.absoluteString, "https://www.instagram.com/p/34/?p=a%2Bb#test")
        XCTAssertNil(active.shareURL(URL(string: "https://www.instagram.com/direct/t/45/")))
        XCTAssertNil(active.shareURL(URL(string: "https://www.instagram.com/accounts/login/")))
        active.options.minimal = true
        XCTAssertFalse(active.blocks(URL(string: "https://www.instagram.com/direct/inbox/")!))
        XCTAssertEqual(active.fallback, "/direct/inbox/")
        XCTAssertEqual(FollowComparison.names(" @Max, max; user_2\nHELLO.t "), ["max", "user_2", "hello.t"])
    }

    @MainActor
    func testOptionalFiltersAndDirectFiles() async throws {
        var active = rules
        active.options = Options(stories: true, notes: true, likes: true, followers: true, documents: true, scheduled: true, from: 0, until: 1440)
        let web = WKWebView(frame: .zero, configuration: try active.configuration())
        web.loadHTMLString("""
            <main><div data-pagelet="story_tray">Story</div><article><a href="/p/2/liked_by/">28</a></article>
            <header><a href="/user/followers/"><span>400</span>followers</a></header>
            <div data-testid="notes-tray">Notes</div><a href="/direct/t/234/">Chat</a></main>
            """, baseURL: URL(string: "https://www.instagram.com/"))
        for _ in 0..<100 where web.isLoading { try await Task.sleep(for: .milliseconds(50)) }
        try await Task.sleep(for: .milliseconds(500))
        let result = try await web.evaluateJavaScript("""
            [getComputedStyle(document.querySelector('[data-pagelet]')).display,
             getComputedStyle(document.querySelector('article a')).display,
             getComputedStyle(document.querySelector('header span')).visibility,
             getComputedStyle(document.documentElement).filter,
             getComputedStyle(document.querySelector('[data-testid]')).display]
            """) as? [String]
        XCTAssertEqual(result, ["none", "none", "hidden", "grayscale(1)", "block"])
        _ = try await web.evaluateJavaScript("history.pushState({}, '', '/direct/inbox/')")
        try await Task.sleep(for: .milliseconds(450))
        let inbox = try await web.evaluateJavaScript("""
            [getComputedStyle(document.querySelector('[data-testid]')).display,
             getComputedStyle(document.querySelector('main > a')).display]
            """) as? [String]
        XCTAssertEqual(inbox, ["none", "inline"])
        let types = try await web.evaluateJavaScript("""
            ['/direct/t/23/', '/accounts/edit/', '/'].map(path => {
                history.replaceState({}, '', path);
                const input = document.createElement('input');
                input.type = 'file';
                input.accept = 'image/*';
                input.onclick = e => e.preventDefault();
                input.click();
                return input.accept;
            })
            """) as? [String]
        XCTAssertEqual(types, ["*/*", "image/*", "image/*,video/*"])
    }

    @MainActor
    func testBlurRevealReuseAndSearch() async throws {
        var active = rules
        active.options = Options(blurFeed: true, storySearch: true)
        let web = WKWebView(frame: CGRect(x: 0, y: 0, width: 390, height: 840), configuration: try active.configuration())
        web.loadHTMLString("""
            <meta name="viewport" content="width=device-width, initial-scale=1">
            <main><div role="list"><a href="/stories/abc/">abc</a><a href="/stories/xyz/">xyz</a></div>
            <article><video width="220" height="250"></video></article></main>
            """, baseURL: URL(string: "https://www.instagram.com/"))
        for _ in 0..<100 where web.isLoading { try await Task.sleep(for: .milliseconds(50)) }
        try await Task.sleep(for: .milliseconds(600))
        let result = try await web.evaluateJavaScript("""
            const search = document.querySelector('input[type="search"]');
            search.value = 'xy'; search.dispatchEvent(new Event('input'));
            const v = document.querySelector('video');
            const r = v.getBoundingClientRect();
            const before = getComputedStyle(v).filter;
            v.dispatchEvent(new MouseEvent('click', {clientX: r.x+30, clientY: r.y+50, bubbles:true, cancelable:true}));
            [before, getComputedStyle(v).filter, ...Array.from(document.links, a => getComputedStyle(a).display)]
            """) as? [String]
        XCTAssertEqual(result, ["blur(20px)", "none", "none", "inline"])
        _ = try await web.evaluateJavaScript("v.setAttribute('poster', 'data:,')")
        let after = try await web.evaluateJavaScript("getComputedStyle(v).filter") as? String
        XCTAssertEqual(after, "blur(20px)")
        _ = try await web.evaluateJavaScript("history.pushState({}, '', '/accounts/login/')")
        try await Task.sleep(for: .milliseconds(550))
        let clean = try await web.evaluateJavaScript("!document.querySelector('input') && getComputedStyle(v).filter === 'none'")
        XCTAssertEqual(clean as? Bool, true)
    }

    @MainActor
    func testVisibleListAndPrivateRoutes() async throws {
        let web = WKWebView(frame: CGRect(x: 0, y: 0, width: 390, height: 840), configuration: try rules.configuration())
        web.loadHTMLString("""
            <main><header><a href="/abc/">abc</a></header><a href="/one/">one</a>
            <a href="/two/">two</a><a href="/one/">one</a>
            <a href="https://example.org/other">other</a><a href="/direct/">Messages</a></main>
            """, baseURL: URL(string: "https://www.instagram.com/user/following/"))
        for _ in 0..<100 where web.isLoading { try await Task.sleep(for: .milliseconds(50)) }
        let source = await FollowSource.load(web)
        XCTAssertEqual(source?.id, "user/following")
        XCTAssertEqual(source?.names, "one two")
        _ = try await web.evaluateJavaScript("history.pushState({}, '', '/direct/inbox/')")
        let ignored = await FollowSource.load(web)
        XCTAssertNil(ignored)

        let suite = UUID().uuidString
        let store = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { store.removePersistentDomain(forName: suite) }
        store.set(["123"], forKey: "lockedThreads")
        let chats = ChatAccess(store: store)
        chats.visit(URL(string: "https://www.instagram.com/direct/t/123/?q=1"))
        XCTAssertTrue(chats.covered)
        chats.visit(URL(string: "https://www.instagram.com/direct/t/124/"))
        XCTAssertFalse(chats.covered)
        store.set(true, forKey: "lockInbox")
        let inbox = ChatAccess(store: store)
        inbox.visit(URL(string: "https://www.instagram.com/direct/inbox/"))
        XCTAssertTrue(inbox.covered)
        inbox.visit(URL(string: "https://www.instagram.com/accounts/login/"))
        XCTAssertFalse(inbox.covered)
        XCTAssertFalse(Navigator.trustedFile(URL(string: "https://cdninstagram.com.example.org/test.pdf")!))
        XCTAssertTrue(Navigator.trustedFile(URL(string: "https://files.cdninstagram.com/test.pdf")!))
    }

    @MainActor
    func testViewerSearchStaysInsideStoryDialog() async throws {
        var active = rules
        active.options.storySearch = true
        let web = WKWebView(frame: .zero, configuration: try active.configuration())
        web.loadHTMLString("""
            <a href="/abc/">Outside</a>
            <div role="dialog"><h2>Зрители</h2>
            <ul><li><a href="/abc/">Abc</a></li><li><a href="/xyz/">Xyz</a></li></ul></div>
            """, baseURL: URL(string: "https://www.instagram.com/stories/me/42/"))
        for _ in 0..<100 where web.isLoading { try await Task.sleep(for: .milliseconds(50)) }
        try await Task.sleep(for: .milliseconds(550))
        let rows = try await web.evaluateJavaScript("""
            const field = document.querySelector('input[type="search"]');
            field.value = '@XY'; field.dispatchEvent(new Event('input'));
            Array.from(document.querySelectorAll('body > a, li'), row => getComputedStyle(row).display !== 'none')
            """) as? [Bool]
        XCTAssertEqual(rows, [true, false, true])
    }
}
