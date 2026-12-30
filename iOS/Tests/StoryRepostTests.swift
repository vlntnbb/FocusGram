import WebKit
import XCTest
@testable import FocusGram

@MainActor
final class StoryRepostTests: XCTestCase {
    private let rules = Rules(feed: false, reels: true, explore: true, mono: false)

    private func render(_ html: String, path: String = "/direct/t/23991/") async throws -> WKWebView {
        let web = WKWebView(frame: CGRect(x: 0, y: 0, width: 390, height: 844), configuration: try rules.configuration())
        web.loadHTMLString("<meta name='viewport' content='width=device-width'>" + html,
                           baseURL: URL(string: "https://www.instagram.com" + path))
        for _ in 0..<120 where web.isLoading { try await Task.sleep(for: .milliseconds(50)) }
        XCTAssertFalse(web.isLoading)
        return web
    }

    func testHandoffUsesOnlyCurrentStoryOrUnlockedThread() {
        func target(_ raw: String, _ id: String? = nil, covered: Bool = false, options: Options = Options()) -> StoryRepost? {
            StoryRepost.target(URL(string: raw), thread: id, covered: covered, options: options)
        }
        let chat = "https://www.instagram.com/direct/t/987/?source=private#chat"
        XCTAssertEqual(target(chat, "987")?.link.absoluteString, "https://www.instagram.com/direct/t/987/")
        XCTAssertNil(target(chat, "987", covered: true))
        XCTAssertNil(target(chat, "888"))
        XCTAssertNil(target("https://www.instagram.com/direct/inbox/", "inbox"))
        XCTAssertEqual(target("https://www.instagram.com/direct/inbox/", "987"), .thread("987"))
        let story = "https://instagram.com/stories/al.ex/1234567890123456789/?igsh=abc#weblink"
        XCTAssertEqual(target(story)?.link.absoluteString, "https://www.instagram.com/stories/al.ex/1234567890123456789/")
        var options = Options()
        options.stories = true
        XCTAssertNil(target(story, options: options))
        XCTAssertNil(target(chat, "987", options: options))
        options.stories = false
        options.direct = true
        XCTAssertNil(target(chat, "987", options: options))
        options.minimal = true
        XCTAssertNil(target(story, options: options))
        for url in ["https://www.instagram.com/stories/highlights/123/","https://instagram.com/stories/archive/",
                    "https://www.instagram.com/stories/alex/%2Fdirect/", "https://www.instagram.com/stories/alex/123/foo",
                    "https://instagram.com.test/stories/alex/123", "https://user@instagram.com/stories/alex/123",
                    "https://www.instagram.com/accounts/login/", "https://instagram.com:444/stories/test/111/",
                    "http://www.instagram.com/stories/test/333", "https://instagram.com/direct/t/987/other/"] {
            XCTAssertNil(target(url, "987"), url)
        }
    }

    func testReusedInboxPanelCannotOpenPreviousThread() async throws {
        let web = try await render("<main data-current-thread-id='42'></main>", path: "/direct/inbox/")
        let old = StoryRepost.thread("42")
        let current = await old.isCurrent(in: web)
        XCTAssertTrue(current)
        _ = try await web.evaluateJavaScript("document.querySelector('main').dataset.currentThreadId = '93'")
        let stale = await old.isCurrent(in: web)
        XCTAssertFalse(stale)
        let updated = await StoryRepost.thread("93").isCurrent(in: web)
        XCTAssertTrue(updated)
    }

    func testViewerHighlightsEditorButNotPublishOrOtherStories() async throws {
        let web = try await render("""
            <main><button>Опубликовать</button><button>Ваша история</button>
              <a href="/create/story/">Добавить в свою историю</a></main>
            """, path: "/stories/name/333/")
        let first = await StoryRepost.inspect(web, highlight: true)
        XCTAssertEqual(first, "editor")
        let marked = try await web.evaluateJavaScript("Array.from(document.querySelectorAll('[data-fg-repost]'),node=>node.tagName)")
        XCTAssertEqual(marked as? [String], ["A"])
        _ = try await web.evaluateJavaScript("history.replaceState(null,'','/stories/highlights/333/')")
        let highlights = await StoryRepost.inspect(web)
        XCTAssertEqual(highlights, "none")
    }

    func testVisibleMentionAndRealEditorAreDistinctAndNeverPublish() async throws {
        let web = try await render("""
            <main><div role="row">
              <span>Alex mentioned you in their story</span>
              <a href="/stories/alex/9999/?igsh=abc">Story</a>
              <button onclick="window.submitted=true">Share</button>
            </div></main>
            """)
        var state = await StoryRepost.inspect(web)
        XCTAssertEqual(state, "mention")
        for label in ["Добавить в свою историю","Add to your story"] {
            _ = try await web.callAsyncJavaScript("""
                document.querySelector("button").textContent=label;
                """, arguments: ["label":label], in:nil, contentWorld:.page)
            state = await StoryRepost.inspect(web, highlight: true)
            XCTAssertEqual(state, "editor")
            let highlighted = try await web.evaluateJavaScript("!!document.querySelector('button[data-fg-repost]') && !window.submitted")
            XCTAssertEqual(highlighted as? Bool, true)
        }
        _ = try await web.evaluateJavaScript("history.replaceState(null,'','/accounts/login/')")
        state = await StoryRepost.inspect(web)
        XCTAssertEqual(state, "none")
    }

    func testIgnoreOrdinaryLinksDisabledControlsAndExpiredMentions() async throws {
        let web = try await render("""
           <main><a href="/stories/alex/99/">Story shared by Alex</a>
           <a href="https://example.org/stories/fake/8/">Add to your story</a>
           <button hidden>Add to your story</button><button disabled>Add to your story</button>
           <div role="row"><a href="/stories/ivan/1234/">Упомянул(-а) вас в своей истории</a>
           <span>История недоступна</span></div></main>
           """)
        let state = await StoryRepost.inspect(web)
        XCTAssertEqual(state, "none")
        _ = try await web.evaluateJavaScript("""
            document.querySelector('main').innerHTML = '<div role="row"><span>Иван упомянул вас в своей истории</span><a href="/stories/ivan/1234/">История</a></div>'; true
            """)
        let changed = await StoryRepost.inspect(web)
        XCTAssertEqual(changed, "mention")
    }
}
