import WebKit
import XCTest
@testable import FocusGram

@MainActor
final class ParityTests: XCTestCase {
    private func page(_ path: String, _ html: String = "<main></main>") async throws -> WKWebView {
        var rules = Rules(feed: false, reels: false, explore: false, mono: false)
        rules.options.trackLists = true
        rules.options.bioFonts = true
        rules.options.hideRead = true
        rules.options.hideSeen = true
        rules.options.saveMedia = true
        rules.options.documents = true
        let config = try rules.configuration()
        let controller = config.userContentController
        let scripts = controller.userScripts.map { $0 }
        controller.removeAllUserScripts()
        let stub = """
            window.calls = 0;
            window.fetch = async () => {
                calls++;
                return new Response(JSON.stringify(window.fixture || {}), {headers:{'Content-Type':'application/json'}});
            };
            """
        controller.addUserScript(WKUserScript(source: stub, injectionTime: .atDocumentStart, forMainFrameOnly: true, in: .page))
        for script in scripts { controller.addUserScript(script) }
        let web = WKWebView(frame: CGRect(x: 0, y: 0, width: 390, height: 844), configuration: config)
        web.loadHTMLString("<meta name='viewport' content='width=device-width'>" + html,
                           baseURL: URL(string: "https://www.instagram.com" + path))
        for _ in 0..<120 where web.isLoading { try await Task.sleep(for: .milliseconds(50)) }
        XCTAssertFalse(web.isLoading)
        return web
    }

    func testListRequiresContiguousPagesAndMatchesRenamedAccountsByID() async throws {
        let web = try await page("/tester/followers/")
        let old = FollowPage(target: "88", users: ["1":"old","3":"third"], complete: true, total: 2)
        func load(_ cursor: String, _ payload: String) async throws -> FollowPage {
            let code = """
                window.fixture = \(payload);
                await fetch('/api/v1/friendships/88/followers/?max_id=\(cursor)');
                await new Promise(resolve => setTimeout(resolve, 80));
                """
            _ = try await web.callAsyncJavaScript(code, arguments: [:], in: nil, contentWorld: .page)
            let result = await FollowSource.load(web)
            return try XCTUnwrap(result?.report?.page)
        }
        let first = try await load("", "{users:[{pk:'1',username:'New'}],next_max_id:'correct',total_count:2}")
        XCTAssertNil(first.compare(to: old))
        let partial = await FollowSource.progress(web)
        XCTAssertEqual(partial.count, 1)
        XCTAssertEqual(partial.total, 2)
        XCTAssertFalse(partial.complete)
        let last = "{users:[{pk:'2',username:'Other'}],has_more:false}"
        let skipped = try await load("skip", last)
        XCTAssertFalse(skipped.complete)
        let full = try await load("correct", last)
        let progress = await FollowSource.progress(web)
        XCTAssertTrue(progress.complete)
        XCTAssertEqual(progress.count, full.users.count)
        let changes = try XCTUnwrap(full.compare(to: old))
        XCTAssertEqual(changes.renamed, ["@old → @new"])
        XCTAssertEqual(changes.added, ["other"])
        XCTAssertEqual(changes.removed, ["third"])
        XCTAssertFalse(FollowPage(target: "88", users: full.users, complete: true, total: 3).valid)
    }

    func testNamesAccumulateAcrossRecycledRowsAndStayWithOneList() async throws {
        let web = try await page("/tester/followers/", """
            <main><a href="/one/">one</a><a href="/two/">two</a>
              <aside><a href="/suggestion/">suggestion</a></aside></main>
            """)
        let visible = await FollowSource.progress(web)
        XCTAssertEqual(visible.count, 2)
        XCTAssertFalse(visible.complete)
        _ = try await web.evaluateJavaScript("document.querySelector('main').innerHTML = '<a href=\"/three/\">three</a>'; true")
        let all = await FollowSource.load(web)
        XCTAssertEqual(all?.names, "one three two")
        XCTAssertNil(all?.report)
        _ = try await web.evaluateJavaScript("""
            history.replaceState({}, '', '/tester/following/');
            document.querySelector('main').innerHTML = '<a href="/four/">four</a>'; true
            """)
        let other = await FollowSource.load(web)
        XCTAssertEqual(other?.names, "four")
        XCTAssertFalse(FollowSource.isRoute("../followers"))
        XCTAssertFalse(FollowSource.isRoute("other/following?redirect=1"))
    }

    func testOnlySelectedActivityRequestsAreBlocked() async throws {
        let web = try await page("/direct/inbox/")
        let result = try await web.callAsyncJavaScript("""
            const names = ['DirectSeenMutation','PolarisStoriesSeenMutation','PolarisDirectSendTypingMutation','PostMutation'];
            const done = [];
            for (const operationName of names) {
                try { await fetch('/api/graphql', {body:JSON.stringify({operationName})}); done.push('ok'); }
                catch (err) { done.push(err.name); }
            }
            return done.concat(String(calls));
            """, arguments: [:], in: nil, contentWorld: .page)
        XCTAssertEqual(result as? [String], ["AbortError", "AbortError", "ok", "ok", "2"])
    }

    func testMaskedInboxAndSelectedChatWithoutURLChange() async throws {
        let web = try await page("/direct/inbox/", """
            <main data-current-thread-id="42"><ul>
            <li data-unread="true" aria-label="before"><a href="/direct/t/42/">secret</a><time datetime="today"></time></li>
            <li><a href="/direct/t/77/">public</a></li>
            </ul></main>
            """)
        let rows = await InboxRefresh.unread(web)
        XCTAssertEqual(rows, ["/direct/t/42/:today"])
        let isolated = UUID().uuidString
        let store = try XCTUnwrap(UserDefaults(suiteName: isolated))
        defer { store.removePersistentDomain(forName: isolated) }
        XCTAssertTrue(InboxRefresh.previewsAllowed(store))
        store.set(["42"], forKey: "lockedThreads")
        XCTAssertFalse(InboxRefresh.previewsAllowed(store))
        let preview = await InboxRefresh.preview(web, key: "/direct/t/42/:today")
        XCTAssertEqual(preview, "secret")
        XCTAssertFalse(InboxRefresh.fingerprint(rows ?? []).joined().contains("/direct/"))
        let result = try await web.callAsyncJavaScript("""
            window.focusGramLocks(['42']);
            const row = document.querySelector('li');
            const fields = [getComputedStyle(row.querySelector('a')).visibility,
                getComputedStyle(document.querySelector('li:last-child a')).visibility, window.focusGramThread()];
            document.querySelector('main').dataset.currentThreadId = '77';
            window.focusGramLocks([]);
            return fields.concat(window.focusGramThread(), row.getAttribute('aria-label'));
            """, arguments: [:], in: nil, contentWorld: .defaultClient)
        XCTAssertEqual(result as? [String], ["hidden","visible","42","77","before"])
    }

    func testAttachmentResponseAndMultiChunkBlob() async throws {
        let web = try await page("/direct/t/204/")
        let raw = try await web.evaluateJavaScript("URL.createObjectURL(new Blob([new Uint8Array(300000).fill(17)],{type:'application/pdf'}))")
        let url = try XCTUnwrap(URL(string: try XCTUnwrap(raw as? String)))
        XCTAssertFalse(MediaExport.localBlob(url, page: URL(string: "https://example.com/")))
        let file = try await MediaExport.copyBlob(url, from: web, document: true)
        defer { try? FileManager.default.removeItem(at: file.deletingLastPathComponent()) }
        XCTAssertEqual(try Data(contentsOf: file), Data(repeating: 17, count: 300000))
        for code in [200, 401] {
            let response = try XCTUnwrap(HTTPURLResponse(url: try XCTUnwrap(web.url), statusCode: code, httpVersion: nil,
                                       headerFields: ["Content-Disposition": "attachment; filename=a.txt"]))
            XCTAssertEqual(Navigator.shouldDownload(response, canDisplay: true), code == 200)
        }
    }

    func testFindsPlayableVideoVariantAndVisibleReel() async throws {
        let web = try await page("/reels/", """
            <article style="display:none"><video></video><a href="/reel/old/"></a></article>
            <article><video width="260" height="300" aria-label="Current"></video><a href="/reel/now/"></a></article>
            """)
        let video = try await web.callAsyncJavaScript("""
            window.fixture={items:[{code:'now', video_versions:[{width:160,url:'https://test.cdninstagram.com/small.mp4'},
              {width:320,url:'https://test.cdninstagram.com/large.mp4'}]}]};
            await fetch('/api/v1/clips/home/');
            await new Promise(resolve => setTimeout(resolve,80));
            return window.__fgVideo('now');
            """, arguments: [:], in: nil, contentWorld: .page)
        XCTAssertEqual(video as? String, "https://test.cdninstagram.com/large.mp4")
        let clip = try await web.callAsyncJavaScript(Navigator.clipQuery, arguments: [:], in: nil, contentWorld: .defaultClient)
        XCTAssertEqual(clip as? [String], ["/reel/now/","Current"])
    }

    func testProfileStyleOnlyEditsSelectedText() async throws {
        let web = try await page("/accounts/edit/", "<textarea name='biography'>Hi Мир</textarea>")
        let value = try await web.callAsyncJavaScript("""
            for(let i=0; i<40 && !document.querySelector('[data-fg-fonts]'); i++) await new Promise(r=>setTimeout(r,80));
            const field = document.querySelector('textarea');
            field.setSelectionRange(0,1);
            document.querySelector('[data-fg-fonts] button:nth-child(2)').click();
            return field.value;
            """, arguments: [:], in: nil, contentWorld: .page)
        XCTAssertEqual(value as? String, "𝐇i Мир")
    }

    func testRestoreDeadlineReelBudgetHistoryAndBreak() throws {
        let id = UUID().uuidString
        let store = try XCTUnwrap(UserDefaults(suiteName: id))
        defer { store.removePersistentDomain(forName: id) }
        let time = Date()
        let end = time.addingTimeInterval(60)
        let activity = Activity(defaults: store)
        activity.start(time, path: "/direct/inbox/", end: end)
        activity.record(from: time, to: time.addingTimeInterval(9), url: URL(string: "https://www.instagram.com/reel/abc/"),
                        keepHistory: true, title: "Test")
        let restored = Activity(defaults: store)
        XCTAssertEqual(restored.resume?.reels, 9)
        XCTAssertEqual(restored.resume?.visited.count, 1)
        XCTAssertTrue(restored.resume?.direct == true)
        XCTAssertEqual(restored.history.first?.title, "Test")
        restored.removeVisits(in: time)
        XCTAssertTrue(Activity(defaults: store).history.isEmpty)
        var options = Options()
        options.cooldown = 2
        let reopen = end.addingTimeInterval(10)
        restored.expireSession(at: reopen, cooldown: options.cooldown)
        XCTAssertNil(restored.resume)
        XCTAssertEqual(restored.wait(at: reopen, options: options), 110)
    }

    #if targetEnvironment(simulator)
    func testTemporaryKeychainPINAndRetryLimit() throws {
        let pin = LocalPIN(account: "test-" + UUID().uuidString)
        defer {
            _ = pin.replace(with: nil)
            for key in ["retryAt.", "failedAttempts."] { UserDefaults.standard.removeObject(forKey: key + pin.account) }
        }
        XCTAssertFalse(pin.replace(with: "short"))
        XCTAssertTrue(pin.replace(with: "123456"))
        XCTAssertTrue(pin.exists)
        XCTAssertTrue(pin.verify("123456"))
        for _ in 0..<5 { XCTAssertFalse(pin.verify("000000")) }
        XCTAssertFalse(pin.verify("123456"))
        XCTAssertTrue(pin.replace(with: nil))
        XCTAssertFalse(pin.exists)
    }
    #endif
}
