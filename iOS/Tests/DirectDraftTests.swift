import WebKit
import XCTest
@testable import FocusGram

@MainActor
final class DirectDraftTests: XCTestCase {
    private let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    private lazy var files = DraftFiles(directory: folder)
    private let store = UserDefaults(suiteName: UUID().uuidString)!
    private lazy var chats = ChatAccess(store: store)
    private let access = Access()

    override func tearDown() async throws {
        try await files.eraseAll()
    }

    private let box = #"<textarea placeholder="Message…" rows="3"></textarea>"#
    private let editor = #"<div role="textbox" aria-label="Сообщение" contenteditable="true" data-lexical-editor="true"><p><br></p></div>"#

    private func render(_ field: String, path: String = "/direct/t/1001/", owner: String = "alex",
                        enabled: Bool = true) async throws -> WKWebView {
        var rules = Rules(feed: false, reels: true, explore: true, mono: false)
        rules.options.directDrafts = enabled
        let web = WKWebView(frame: CGRect(x: 0, y: 0, width: 390, height: 844), configuration: try rules.configuration())
        let url = try XCTUnwrap(URL(string: "https://www.instagram.com" + path))
        chats.visit(url)
        let drafts = DirectDrafts(files: files)
        drafts.chats = chats
        drafts.access = access
        drafts.active = true
        drafts.attach(to: web)
        web.loadHTMLString("""
            <meta name="viewport" content="width=device-width">
            <nav><a aria-label="Profile" href="/\(owner)/">Profile</a></nav>
            <main>\(field)<button onclick="window.sent=true">Send</button></main>
            """, baseURL: url)
        for _ in 0..<120 where web.isLoading { try await Task.sleep(for: .milliseconds(50)) }
        XCTAssertFalse(web.isLoading)
        return web
    }

    private func focus(_ web: WKWebView) async throws -> String {
        _ = try await web.evaluateJavaScript("document.querySelector('textarea,[contenteditable]').focus()")
        try await Task.sleep(for: .milliseconds(140))
        let value = try await web.evaluateJavaScript("""
            (()=>{const el = document.activeElement; return el.value ?? el.innerText;})()
            """)
        return try XCTUnwrap(value as? String)
    }

    private func enter(_ text: String, in web: WKWebView) async throws {
        _ = try await web.callAsyncJavaScript("""
            const el = document.querySelector('textarea,[contenteditable]');
            el.focus();
            document.execCommand('selectAll');
            document.execCommand(text ? 'insertText' : 'delete', false, text);
            """, arguments: ["text":text], in: nil, contentWorld: .page)
    }

    func testReopeningDirectRestoresUnsentTextAndHonorsManualDeletion() async throws {
        let message = "Первый ответ 🐬\nЕщё одна строка"
        var original: WKWebView? = try await render(box)
        try await enter(message, in: XCTUnwrap(original))
        original?.stopLoading()
        original = nil
        let again = try await render(box)
        let text = try await focus(again)
        XCTAssertEqual(text, message)
        let values = try folder.resourceValues(forKeys: [.isExcludedFromBackupKey])
        XCTAssertEqual(values.isExcludedFromBackup, true)
        try await enter("", in: again)
        let opened = try await render(box)
        let empty = try await focus(opened)
        XCTAssertEqual(empty, "")
    }

    func testRichEditorRestoresAndOnlyClearsAfterTheSiteEmptiesIt() async throws {
        let first = try await render(editor)
        try await enter("Ответ 🦉\nстрока 2\n\nещё", in: first)
        let web = try await render(editor)
        let restored = try await focus(web)
        XCTAssertEqual(restored, "Ответ 🦉\nстрока 2\n\nещё")
        let sent = try await web.evaluateJavaScript("!!window.sent")
        XCTAssertEqual(sent as? Bool, false)
        _ = try await web.evaluateJavaScript("document.querySelector('button').click()")
        let retry = try await render(editor)
        let preserved = try await focus(retry)
        XCTAssertEqual(preserved, "Ответ 🦉\nстрока 2\n\nещё")
        _ = try await retry.evaluateJavaScript("""
            document.querySelector('button').onclick = () => {
                document.querySelector('[contenteditable]').innerHTML = '<p><br></p>';
            };
            document.querySelector('button').click()
            """)
        try await Task.sleep(for: .milliseconds(150))
        let after = try await render(box)
        let text = try await focus(after)
        XCTAssertEqual(text, "")
    }

    func testProfileThreadAndFieldIsolation() async throws {
        let first = try await render(box)
        try await enter("draft for alex", in: first)
        let otherChat = try await render(box, path: "/direct/t/1002/")
        let untouched = try await focus(otherChat)
        XCTAssertEqual(untouched, "")
        try await enter("other", in: otherChat)
        let otherProfile = try await render(box, owner: "bob")
        let empty = try await focus(otherProfile)
        XCTAssertEqual(empty, "")
        let search = try await render(#"<textarea dir="auto" placeholder="Поиск"></textarea>"#)
        try await enter("query", in: search)
        let prefilled = try await render(#"<textarea placeholder="Message">website text</textarea>"#)
        let unchanged = try await focus(prefilled)
        XCTAssertEqual(unchanged, "website text")
        let correct = try await render(box)
        let result = try await focus(correct)
        XCTAssertEqual(result, "draft for alex")
    }

    func testDisabledAndCoveredThreadsNeverLoadDrafts() async throws {
        let first = try await render(box)
        try await enter("private", in: first)
        let disabled = try await render(box, enabled: false)
        let empty = try await focus(disabled)
        XCTAssertEqual(empty, "")
        try await enter("not saved", in: disabled)
        store.set(["1001"], forKey: "lockedThreads")
        chats = ChatAccess(store: store)
        let locked = try await render(box)
        XCTAssertTrue(chats.covered)
        let privateText = try await focus(locked)
        XCTAssertEqual(privateText, "")
        try await enter("locked", in: locked)
        store.removeObject(forKey: "lockedThreads")
        chats = ChatAccess(store: store)
        let open = try await render(box)
        let text = try await focus(open)
        XCTAssertEqual(text, "private")
        try await files.eraseAll()
        let erased = try await render(box)
        let result = try await focus(erased)
        XCTAssertEqual(result, "")
    }

    func testReusedInboxAndLoginNavigation() async throws {
        let first = try await render(box)
        try await enter("existing", in: first)
        let web = try await render(#"<div data-current-thread-id="1001"></div>"# + box, path: "/direct/inbox/")
        chats.visit(URL(string: "https://www.instagram.com/direct/t/1001/"))
        let text = try await focus(web)
        XCTAssertEqual(text, "existing")
        _ = try await web.evaluateJavaScript("""
            document.querySelector("textarea").blur()
            document.querySelector("textarea").value = "";
            document.querySelector("[data-current-thread-id]").dataset.currentThreadId="1002";
            """)
        let other = try await focus(web)
        XCTAssertEqual(other, "")
        _ = try await web.evaluateJavaScript("""
            document.querySelector("textarea").blur()
            history.replaceState(null, "", "/accounts/login/");
            """)
        try await enter("ignored", in: web)
        let again = try await render(box)
        let preserved = try await focus(again)
        XCTAssertEqual(preserved, "existing")
    }
}
