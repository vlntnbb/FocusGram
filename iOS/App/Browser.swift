import SwiftUI
import WebKit

struct Rules: Encodable {
    var feed, reels, explore, mono: Bool

    var autoplay = false
    var hideAds = true
    var recommendations = false
    var options = Options()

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
                source: try String(contentsOf: file, encoding: .utf8)
                    .replacingOccurrences(of: "__DOCUMENTS__", with: options.documents ? "true" : "false"),
                injectionTime: .atDocumentStart,
                forMainFrameOnly: true, in: .page
            ))
        }
        return config
    }

    func blocks(_ url: URL) -> Bool {
        guard ["instagram.com", "www.instagram.com"].contains(url.host?.lowercased()) else { return false }
        let section = url.pathComponents.dropFirst().first?.lowercased()
        return (reels && (section == "reel" || section == "reels")) ||
            (explore && section == "explore") ||
            ((options.stories || options.minimal) && section == "stories") ||
            (options.hideDirect && section == "direct") ||
            ((options.shop || options.minimal) && ["shop", "shopping"].contains(section))
    }

    func script() throws -> String {
        let json = String(decoding: try JSONEncoder().encode(self), as: UTF8.self)
        return try ["Filters", "Calm"].map { name in
            let file = Bundle.main.url(forResource: name, withExtension: "js")!
            return try String(contentsOf: file, encoding: .utf8).replacingOccurrences(of: "__RULES__", with: json)
        }.joined(separator: "\n")
    }
}

@MainActor
final class Navigator: NSObject, ObservableObject, WKNavigationDelegate {
    let web: WKWebView
    let session: Session
    @Published var failed = false
    @Published var loading = true
    @Published var external: URL?
    @Published var share: URL?
    @Published var failureMessage: String?
    var downloaded: URL?
    var download: WKDownload?
    var exhaustedReels = false
    private var prepared = false

    init(session: Session) {
        self.session = session
        let config = try? session.rules.configuration()
        web = WKWebView(frame: .zero, configuration: config ?? WKWebViewConfiguration())
        super.init()
        web.navigationDelegate = self
        web.allowsBackForwardNavigationGestures = true
        let pull = UIRefreshControl()
        pull.addTarget(self, action: #selector(refresh), for: .valueChanged)
        web.scrollView.refreshControl = pull
        guard config != nil else { failed = true; loading = false; return }
        prepare()
    }

    private func prepare() {
        loading = true
        failed = false
        Task {
            do {
                if let list = try await session.rules.blockers() {
                    web.configuration.userContentController.add(list)
                }
                prepared = true
                open(session.path)
            } catch {
                failed = true
                loading = false
            }
        }
    }

    @objc func refresh() {
        if !prepared { if !loading { prepare() }; return }
        if failed || web.url == nil { open(session.path) } else { web.reload() }
    }

    func restrictReels() {
        exhaustedReels = true
        var limited = session.rules
        limited.reels = true
        if let config = try? limited.configuration() {
            let scripts = web.configuration.userContentController
            scripts.removeAllUserScripts()
            for script in config.userContentController.userScripts { scripts.addUserScript(script) }
        }
        open(limited.fallback)
    }

    func open(_ path: String) {
        guard prepared else { return }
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
        if action.shouldPerformDownload && action.navigationType == .linkActivated &&
            session.rules.options.documents && isAttachment(url) {
            decisionHandler(.download)
            return
        }
        if session.rules.blocks(url) || (exhaustedReels && ["reel", "reels"].contains(url.pathComponents.dropFirst().first)) {
            decisionHandler(.cancel)
            open(session.rules.fallback)
            return
        }
        if !["instagram.com", "facebook.com", "meta.com"].contains(where: { host == $0 || host.hasSuffix("." + $0) }) || host == "l.instagram.com" {
            decisionHandler(.cancel)
            if action.navigationType == .linkActivated { external = session.rules.cleaned(url) }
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

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        loading = false
        web.scrollView.refreshControl?.endRefreshing()
    }

    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        web.scrollView.refreshControl?.endRefreshing()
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
    let activity: Activity
    let close: (String?) -> Void
    @StateObject private var chats = ChatAccess()
    @State private var sharing = false
    @State private var comparison: FollowSource?
    @EnvironmentObject private var access: Access
    @State private var last: Date?
    @State private var ended = false
    @State private var notice: String?
    @State private var nextReminder: Date
    @State private var visibleEnd: Date

    init(session: Session, activity: Activity, close: @escaping (String?) -> Void) {
        _nav = StateObject(wrappedValue: Navigator(session: session))
        self.close = close
        self.activity = activity
        _nextReminder = State(initialValue: Date().addingTimeInterval(300))
        _visibleEnd = State(initialValue: session.end)
    }

    private var options: Options { nav.session.rules.options }

    private func shareLink() {
        if let link = nav.session.rules.shareURL(nav.web.url) {
            nav.share = link
        } else { notice = "Открой пост, историю или профиль" }
    }

    private func finish(_ message: String?) {
        guard !ended else { return }
        ended = true
        if options.notifyEnd { Reminders.cancel() }
        activity.finish(at: min(.now, nav.session.end), cooldown: options.cooldown)
        nav.cleanup()
        close(message)
    }

    private func tick(_ now: Date) {
        guard !ended else { return }
        if let start = last {
            activity.record(from: start, to: min(now, nav.session.end), url: nav.web.url, keepHistory: options.history)
        }
        last = phase == .active ? now : nil
        let left = activity.remaining(at: now, limit: options.daily)
        if left <= 0 { finish("Дневной лимит исчерпан"); return }
        if now >= nav.session.end { finish("Время вышло"); return }
        let midnight = Calendar.current.dateInterval(of: .day, for: now)!.end
        let end = left.isFinite && left < midnight.timeIntervalSince(now) ? min(nav.session.end, now.addingTimeInterval(left)) : nav.session.end
        if abs(visibleEnd.timeIntervalSince(end)) > 0.25 { visibleEnd = end }
        if options.reelLimit > 0 && !nav.session.rules.reels && !nav.exhaustedReels &&
            activity.usage(now).reels >= Double(options.reelLimit * 60) {
            nav.restrictReels()
            notice = "Лимит Reels на сегодня исчерпан"
        } else if options.reminders && now >= nextReminder {
            nextReminder = now.addingTimeInterval(300)
            notice = "Осталось \(Activity.duration(end.timeIntervalSince(now)))"
        }
    }

    var body: some View {
        ZStack {
            if nav.failed {
                ContentUnavailableView {
                    Label("Instagram недоступен", systemImage: "wifi.exclamationmark")
                } actions: {
                    Button("Повторить") { nav.refresh() }
                }
            } else {
                WebPage(navigator: nav).overlay { if nav.loading { ProgressView() } }
            }
        }
        .overlay(alignment: .top) {
            SessionControls(end: visibleEnd,
                            close: { tick(.now); finish(nil) },
                            back: { nav.web.goBack() },
                            direct: options.hideDirect ? nil : { nav.open("/direct/inbox/") },
                            refresh: { nav.refresh() },
                            thread: chats.current != nil && chats.current != "inbox" && !chats.all,
                            locked: chats.protected,
                            share: {
                                if chats.current != nil && chats.current != "inbox" && !chats.all {
                                    chats.toggleCurrent()
                                } else if options.saveMedia || FollowSource.key(nav.web.url) != nil { sharing = true }
                                else { shareLink() }
                            })
        }
        .allowsHitTesting(!chats.covered)
        .accessibilityHidden(chats.covered)
        .overlay {
            if chats.covered {
                ChatCover(chats: chats) { finish(nil) }
            } else if phase != .active && (access.required || chats.protected) {
                Color.black.ignoresSafeArea()
            }
        }
        .onReceive(nav.web.publisher(for: \.url)) { url in
            chats.visit(url)
            if chats.covered {
                nav.web.endEditing(true)
                nav.web.pauseAllMediaPlayback()
                nav.share = nil
                sharing = false
            }
        }
        .onChange(of: chats.failure) { _, failed in
            if failed && !chats.covered { notice = "Доступ не подтверждён" }
        }
        .onChange(of: chats.conversations) { _, _ in
            notice = chats.protected ? "Блокировка чата включена" : "Блокировка чата снята"
        }
        .confirmationDialog("Поделиться", isPresented: $sharing) {
            Button("Отправить ссылку") { shareLink() }
            if FollowSource.key(nav.web.url) != nil {
                Button("Сравнить загруженные имена") {
                    Task {
                        if let source = await FollowSource.load(nav.web) {
                            comparison = source
                        } else { notice = "Не удалось найти имена в открытом списке" }
                    }
                }
            } else if options.saveMedia {
                Button("Сохранить фото или видео") { nav.saveVisibleMedia() }
            }
            Button("Отмена", role: .cancel) {}
        }
        .overlay(alignment: .bottom) {
            if let notice {
                Text(notice).font(.subheadline.bold()).padding().background(.ultraThinMaterial, in: Capsule())
                    .padding(.bottom, 64).allowsHitTesting(false)
                    .task(id: notice) {
                        do { try await Task.sleep(for: .seconds(3)) } catch { return }
                        self.notice = nil
                    }
            }
        }
        .onAppear { tick(.now) }
        .onDisappear {
            if !ended {
                if options.notifyEnd { Reminders.cancel() }
                activity.finish(at: min(.now, nav.session.end), cooldown: options.cooldown)
                nav.cleanup()
            }
        }
        .onReceive(Timer.publish(every: 0.5, on: .main, in: .common).autoconnect()) { now in
            if phase == .active { tick(now) }
        }
        .onChange(of: phase) { _, value in
            tick(.now)
            if value == .background {
                chats.reset()
                if chats.covered { nav.web.pauseAllMediaPlayback(); nav.web.endEditing(true) }
            }
            if value != .active { activity.save(.now) }
        }
        .onChange(of: nav.failureMessage) { _, item in
            if let item { notice = item; nav.failureMessage = nil }
        }
        .sheet(item: $comparison) { source in
            NavigationStack {
                FollowComparison(source: source).toolbar { Button("Готово") { comparison = nil } }
            }
        }
        .sheet(isPresented: Binding(get: { nav.share != nil }, set: { if !$0 { nav.share = nil } }),
               onDismiss: { nav.removeFile() }) {
            if let url = nav.share { ShareView(url: url).presentationDetents([.medium, .large]) }
        }
        .alert("Открыть в браузере?", isPresented: Binding(get: { nav.external != nil }, set: { if !$0 { nav.external = nil } })) {
            Button("Открыть") { if let url = nav.external { openURL(url) } }
            Button("Отмена", role: .cancel) {}
        } message: { Text(nav.external?.host ?? "") }
    }
}
