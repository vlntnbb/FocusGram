import SwiftUI
import WebKit

struct Rules: Encodable {
    let feed, reels, explore, mono: Bool

    var autoplay = false
    var hideAds = true
    var recommendations = false

    var feedPath: String { recommendations ? "/" : "/?variant=following" }

    @MainActor
    func configuration() throws -> WKWebViewConfiguration {
        let config = WKWebViewConfiguration()
        config.allowsInlineMediaPlayback = true
        config.mediaTypesRequiringUserActionForPlayback = autoplay ? .audio : .all
        config.userContentController.addUserScript(WKUserScript(
            source: try script(), injectionTime: .atDocumentStart,
            forMainFrameOnly: true, in: .defaultClient
        ))
        // Intercept the site's picker and playback calls in the page's JS world.
        let pageScripts = autoplay ? ["PostMedia"] : ["PostMedia", "Playback"]
        for name in pageScripts {
            let file = Bundle.main.url(forResource: name, withExtension: "js")!
            config.userContentController.addUserScript(WKUserScript(
                source: try String(contentsOf: file, encoding: .utf8), injectionTime: .atDocumentStart,
                forMainFrameOnly: true, in: .page
            ))
        }
        return config
    }

    func blocks(_ url: URL) -> Bool {
        guard ["instagram.com", "www.instagram.com"].contains(url.host?.lowercased()) else { return false }
        let section = url.pathComponents.dropFirst().first?.lowercased()
        return (reels && (section == "reel" || section == "reels")) ||
            (explore && section == "explore")
    }

    func script() throws -> String {
        let file = Bundle.main.url(forResource: "Filters", withExtension: "js")!
        let json = String(decoding: try JSONEncoder().encode(self), as: UTF8.self)
        return try String(contentsOf: file, encoding: .utf8).replacingOccurrences(of: "__RULES__", with: json)
    }
}

@MainActor
final class Navigator: NSObject, ObservableObject, WKNavigationDelegate {
    let web: WKWebView
    let session: Session
    @Published var failed = false
    @Published var loading = true
    @Published var external: URL?

    init(session: Session) {
        self.session = session
        let config = try? session.rules.configuration()
        web = WKWebView(frame: .zero, configuration: config ?? WKWebViewConfiguration())
        super.init()
        web.navigationDelegate = self
        web.allowsBackForwardNavigationGestures = true
        if config != nil { open(session.path) } else { failed = true }
    }

    func open(_ path: String) {
        failed = false
        loading = true
        web.load(URLRequest(url: URL(string: "https://www.instagram.com" + path)!))
    }

    func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction,
                 decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
        guard action.targetFrame?.isMainFrame != false else { return decisionHandler(.allow) }
        guard let url = action.request.url, url.scheme == "https", let host = url.host?.lowercased() else {
            return decisionHandler(.cancel)
        }
        if session.rules.blocks(url) {
            decisionHandler(.cancel)
            open("/direct/inbox/")
            return
        }
        if !["instagram.com", "facebook.com", "meta.com"].contains(where: { host == $0 || host.hasSuffix("." + $0) }) || host == "l.instagram.com" {
            decisionHandler(.cancel)
            if action.navigationType == .linkActivated { external = url }
            loading = false
            return
        }
        if action.targetFrame == nil {
            decisionHandler(.cancel)
            web.load(action.request)
            return
        }
        decisionHandler(.allow)
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) { loading = false }

    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        if (error as NSError).code != NSURLErrorCancelled { failed = true; loading = false }
    }

    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        self.webView(webView, didFailProvisionalNavigation: navigation, withError: error)
    }

    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) { failed = true; loading = false }
}

struct WebPage: UIViewRepresentable {
    let navigator: Navigator
    func makeUIView(context: Context) -> WKWebView { navigator.web }
    func updateUIView(_ uiView: WKWebView, context: Context) {}
    static func dismantleUIView(_ uiView: WKWebView, coordinator: ()) { uiView.stopLoading() }
}

struct Browser: View {
    @StateObject private var nav: Navigator
    @Environment(\.openURL) private var openURL
    @Environment(\.scenePhase) private var phase
    let close: (Bool) -> Void

    init(session: Session, close: @escaping (Bool) -> Void) {
        _nav = StateObject(wrappedValue: Navigator(session: session))
        self.close = close
    }

    var body: some View {
        ZStack {
            if nav.failed {
                ContentUnavailableView {
                    Label("Instagram недоступен", systemImage: "wifi.exclamationmark")
                } actions: {
                    Button("Повторить") { nav.open(nav.session.path) }
                }
            } else {
                WebPage(navigator: nav).overlay { if nav.loading { ProgressView() } }
            }
        }
        .overlay(alignment: .top) {
            SessionControls(end: nav.session.end,
                            close: { close(false) },
                            back: { nav.web.goBack() },
                            direct: { nav.open("/direct/inbox/") },
                            refresh: { if nav.failed { nav.open(nav.session.path) } else { nav.web.reload() } })
        }
        .onReceive(Timer.publish(every: 0.5, on: .main, in: .common).autoconnect()) { now in
            if now >= nav.session.end { close(true) }
        }
        .onChange(of: phase) { _, value in
            if value == .active && Date() >= nav.session.end { close(true) }
        }
        .alert("Открыть в браузере?", isPresented: Binding(get: { nav.external != nil }, set: { if !$0 { nav.external = nil } })) {
            Button("Открыть") { if let url = nav.external { openURL(url) } }
            Button("Отмена", role: .cancel) {}
        } message: { Text(nav.external?.host ?? "") }
    }
}
