import WebKit
import XCTest
@testable import FocusGram

@MainActor
final class ComposerTests: XCTestCase {
    private func render(_ html: String, path: String = "/") async throws -> WKWebView {
        let rules = Rules(feed: false, reels: false, explore: false, mono: false)
        let web = WKWebView(frame: CGRect(x: 0, y: 0, width: 390, height: 844), configuration: try rules.configuration())
        web.loadHTMLString(html, baseURL: URL(string: "https://www.instagram.com" + path))
        for _ in 0..<120 where web.isLoading { try await Task.sleep(for: .milliseconds(50)) }
        return web
    }

    func testMultiSelectOnlyForPostsIncludingDetachedControls() async throws {
        let web = try await render("<main></main>")
        let values = try await web.evaluateJavaScript("""
            (() => {
                function choose(path, accept, name='', capture=false) {
                    history.replaceState({}, '', path);
                    const input = document.createElement('input');
                    input.type = 'file';
                    input.name = name;
                    input.accept = accept;
                    if(capture) input.setAttribute('capture', 'environment');
                    input.onclick = event => event.preventDefault();
                    input.click();
                    return input.multiple;
                }
                return [choose('/', 'image/*'), choose('/?variant=following', 'image/*,video/*'),
                        choose('/create/select/', '.jpg,.png,.mp4'), choose('/create/', 'video/mp4'),
                        choose('/direct/t/43/', 'image/*'), choose('/accounts/edit/', 'image/*'),
                        choose('/', 'image/*','avatar'), choose('/', 'image/*','',true),
                        choose('/', 'application/pdf'), choose('/stories/123/', 'image/*')];
            })()
            """) as? [Bool]
        XCTAssertEqual(values, [true,true,true,true,false,false,false,false,false,false])
    }

    func testPickerPermissionsAreScopedToInstagramComposer() {
        for url in ["https://www.instagram.com/?variant=following", "https://instagram.com/create/select/"] {
            XCTAssertTrue(PostPicker.composer(URL(string: url)))
        }
        for url in ["https://instagram.com.accounts.test/create/", "https://www.instagram.com/direct/t/3/",
                    "http://instagram.com/", "https://www.instagram.com/accounts/edit/"] {
            XCTAssertFalse(PostPicker.composer(URL(string: url)))
        }
    }

    func testZoomSurvivesRestrictiveViewport() async throws {
        let web = try await render("""
            <meta name="viewport" content="width=device-width,initial-scale=1,maximum-scale=1,user-scalable=no">
            <article><video width="370"></video><img width="370" height="420"></article>
            """)
        web.layoutIfNeeded()
        let scale = web.scrollView.minimumZoomScale
        XCTAssertGreaterThan(web.scrollView.maximumZoomScale, scale)
        web.scrollView.setZoomScale(scale * 2, animated: false)
        XCTAssertGreaterThan(web.scrollView.zoomScale, scale)
    }
}
