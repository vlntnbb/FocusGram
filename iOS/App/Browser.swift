import SwiftUI
import WebKit
import Combine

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
        config.ignoresViewportScaleLimits = true
        config.mediaTypesRequiringUserActionForPlayback = autoplay ? .audio : .all
        config.userContentController.addUserScript(WKUserScript(
            source: try script(), injectionTime: .atDocumentStart,
            forMainFrameOnly: true, in: .defaultClient
        ))
        // Intercept the site's picker and playback calls in the page's JS world.
        var pageScripts = autoplay ? ["PostMedia"] : ["PostMedia", "Playback"]
        let flags = ["trackLists": options.trackLists, "saveMedia": options.saveMedia, "bioFonts": options.bioFonts,
                     "hideSeen": options.hideSeen, "hideRead": options.hideRead, "hideTyping": options.hideTyping]
        if flags.values.contains(true) { pageScripts.append("SiteTools") }
        let siteOptions = String(decoding: try JSONEncoder().encode(flags), as: UTF8.self)
        for name in pageScripts {
            let file = Bundle.main.url(forResource: name, withExtension: "js")!
            config.userContentController.addUserScript(WKUserScript(
                source: try String(contentsOf: file, encoding: .utf8)
                    .replacingOccurrences(of: "__SITE_OPTIONS__", with: siteOptions)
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
        let locked = UserDefaults.standard.stringArray(forKey: "lockedThreads") ?? []
        let ids = String(decoding: try JSONEncoder().encode(locked), as: UTF8.self)
        var scripts = ["Filters", "Calm", "PrivateChats", "FollowNames", "StoryRepost"]
        if options.directDrafts && !options.hideDirect { scripts.append("DirectDrafts") }
        return try scripts.map { name in
            let file = Bundle.main.url(forResource: name, withExtension: "js")!
            return try String(contentsOf: file, encoding: .utf8)
                .replacingOccurrences(of: "__LOCKED_THREADS__", with: ids)
                .replacingOccurrences(of: "__TRACK_NAMES__", with: options.trackLists ? "true" : "false")
                .replacingOccurrences(of: "__RULES__", with: json)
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
    var attachmentRequest: URL?
    var exportTask: Task<Void, Never>?
    var download: WKDownload?
    var exhaustedReels = false
    let liveTimer = LiveTimer()
    let postPicker = PostPicker()
    let drafts = DirectDrafts()
    private var currentClip: (URL, String?)?
    private var clipPage: URL?

    var currentShareURL: URL? {
        let target = web.url == clipPage ? currentClip?.0 ?? web.url : web.url
        return session.rules.shareURL(target)
    }
    private var scanning = false
    private var lastScan = Date.distantPast

    func visibleReel(at now: Date) -> (URL?, String?) {
        guard let page = web.url, ["www.instagram.com", "instagram.com"].contains(page.host),
              ["reel", "reels"].contains(page.pathComponents.dropFirst().first) else {
            currentClip = nil
            return (web.url, nil)
        }
        if clipPage != page { currentClip = nil; clipPage = page }
        if !scanning && now.timeIntervalSince(lastScan) >= 0.45 {
            scanning = true
            lastScan = now
            Task {
                defer { scanning = false }
                let result = try? await web.callAsyncJavaScript(Self.clipQuery, arguments: [:], in: nil, contentWorld: .defaultClient) as? [String]
                guard web.url == page else { currentClip = nil; return }
                guard let result, result.count == 2, let target = URL(string: result[0], relativeTo: page)?.absoluteURL,
                      ReelVisit.path(for: target) != nil else { currentClip = nil; return }
                currentClip = (target, result[1].isEmpty ? nil : String(result[1].prefix(140)))
            }
        }
        return (currentClip?.0 ?? page, currentClip?.1)
    }

    static let clipQuery = #"""
        const area = video => {
            const r = video.getBoundingClientRect();
            return Math.max(0, Math.min(innerHeight,r.bottom)-Math.max(0,r.top)) *
                   Math.max(0, Math.min(innerWidth,r.right)-Math.max(0,r.left));
        };
        const v = [...document.querySelectorAll('video')].filter(v => area(v) > 4000).sort((a,b) => area(b)-area(a))[0];
        if (!v) return [];
        for (let parent = v.parentElement; parent && parent !== document.body; parent = parent.parentElement) {
            if (parent.querySelectorAll('video').length > 1) break;
            const link = parent.querySelector('a[href^="/reel/"],a[href^="/reels/"]');
            if (link) return [link.pathname, v.getAttribute('aria-label') || parent.querySelector('h2,[data-testid="caption"]')?.textContent?.trim().slice(0,140) || ''];
        }
        return [location.pathname, v.getAttribute('aria-label') || ''];
        """#
    private var prepared = false

    init(session: Session) {
        self.session = session
        let config = try? session.rules.configuration()
        web = WKWebView(frame: .zero, configuration: config ?? WKWebViewConfiguration())
        super.init()
        web.navigationDelegate = self
        if session.rules.options.directDrafts && !session.rules.options.hideDirect {
            drafts.attach(to: web)
            drafts.failure = { [weak self] in self?.failureMessage = "Не удалось открыть или сохранить черновик Direct" }
        }
        postPicker.attach(to: web)
        postPicker.feedback = { [weak self] in self?.failureMessage = $0 }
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

    func refreshScripts() {
        var limited = session.rules
        limited.reels = exhaustedReels || limited.reels
        if let config = try? limited.configuration() {
            let scripts = web.configuration.userContentController
            scripts.removeAllUserScripts()
            for script in config.userContentController.userScripts { scripts.addUserScript(script) }
        }
    }

    func restrictReels() {
        exhaustedReels = true
        refreshScripts()
        open(session.rules.fallback)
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
        let pending = attachmentRequest
        attachmentRequest = nil
        if let blob = action.request.url, MediaExport.localBlob(blob, page: web.url),
           action.navigationType == .linkActivated, session.rules.options.documents,
           web.url?.path.hasPrefix("/direct/t/") == true {
            decisionHandler(.cancel)
            export(blob, document: true)
            return
        }
        guard let url = action.request.url, url.scheme == "https", let host = url.host?.lowercased() else {
            return decisionHandler(.cancel)
        }
        if (action.navigationType == .linkActivated || pending == url) && session.rules.options.documents && isAttachment(url) {
            if action.shouldPerformDownload { decisionHandler(.download); return }
            if ["cdninstagram.com", "fbcdn.net"].contains(where: { host == $0 || host.hasSuffix("." + $0) }) {
                decisionHandler(.download)
                return
            }
            attachmentRequest = url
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
    @State private var readingThread = false
    @State private var lastChatURL: URL?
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
        if let link = nav.currentShareURL {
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

    private func checkChat() {
        guard !readingThread, let page = nav.web.url, ChatAccess.route(page) == "inbox" else { return }
        readingThread = true
        Task {
            defer { readingThread = false }
            let id = try? await nav.web.callAsyncJavaScript("return window.focusGramThread?.() || ''",
                                                           arguments: [:], in: nil, contentWorld: .defaultClient) as? String
            guard let id, nav.web.url == page else { return }
            if id.isEmpty { chats.visit(page) }
            else if id.range(of: "^[0-9A-Za-z_-]{1,80}$", options: .regularExpression) != nil {
                chats.visit(URL(string: "https://www.instagram.com/direct/t/" + id + "/"))
            }
        }
    }

    private func tick(_ now: Date) {
        guard !ended else { return }
        if phase == .active { checkChat() }
        if let start = last {
            let (page, title) = nav.visibleReel(at: now)
            activity.record(from: start, to: min(now, nav.session.end), url: page, keepHistory: options.history, title: title)
        }
        last = phase == .active ? now : nil
        let left = activity.remaining(at: now, limit: options.daily)
        if left <= 0 { finish("Дневной лимит исчерпан"); return }
        if now >= nav.session.end { finish("Время вышло"); return }
        let midnight = Calendar.current.dateInterval(of: .day, for: now)!.end
        let end = left.isFinite && left < midnight.timeIntervalSince(now) ? min(nav.session.end, now.addingTimeInterval(left)) : nav.session.end
        if abs(visibleEnd.timeIntervalSince(end)) > 0.25 {
            visibleEnd = end
            if options.liveTimer { try? nav.liveTimer.show(end: end) }
        }
        let spent = options.reelLimit > 0 && activity.usage(now).reels >= Double(options.reelLimit * 60)
        let sessionSpent = options.reelSession > 0 && (activity.resume?.reels ?? 0) >= Double(options.reelSession * 60)
        if !nav.session.rules.reels && !nav.exhaustedReels && (spent || sessionSpent) {
            nav.restrictReels()
            notice = spent ? "Лимит Reels на сегодня исчерпан" : "Лимит Reels на этот сеанс исчерпан"
        } else if options.reminders && now >= nextReminder {
            nextReminder = now.addingTimeInterval(300)
            notice = "Осталось \(Activity.duration(end.timeIntervalSince(now)))"
        }
    }

    private var repostTarget: StoryRepost? {
        guard !ended, !nav.failed, !nav.loading, !access.required || access.unlocked else { return nil }
        return StoryRepost.target(nav.web.url, thread: chats.current, covered: chats.covered, options: options)
    }

    private var page: some View {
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
            SessionControls(end: visibleEnd, reelCount: activity.resume?.visited.count ?? 0,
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
                            }) { expanded, collapse in
                if let target = repostTarget {
                    RepostControl(target: target, web: nav.web, expanded: expanded,
                                  allowed: { target == repostTarget }, collapse: collapse)
                        .id(target.link)
                }
            }
        }
        .overlay(alignment: .bottom) {
            if options.trackLists, let route = FollowSource.key(lastChatURL), !nav.failed {
                FollowButton(web: nav.web, route: route) { comparison = $0 }.id(route)
            }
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
    }

    private var guardedPage: some View {
        page
        .onReceive(nav.web.publisher(for: \.url).removeDuplicates()) { url in
            guard url != lastChatURL else { return }
            lastChatURL = url
            chats.visit(url)
        }
        .onChange(of: chats.covered) { _, covered in
            if covered {
                nav.web.endEditing(true)
                nav.web.pauseAllMediaPlayback()
                nav.share = nil
                sharing = false
            }
        }
        .onChange(of: chats.failure) { _, failed in
            if failed && !chats.covered { notice = "Доступ не подтверждён" }
        }
        .onChange(of: chats.conversations) { _, keys in
            nav.refreshScripts()
            nav.web.callAsyncJavaScript("window.focusGramLocks?.(ids)", arguments: ["ids": Array(keys)],
                                        in: nil, in: .defaultClient, completionHandler: nil)
            notice = chats.protected ? "Блокировка чата включена" : "Блокировка чата снята"
        }
    }

    private var content: some View {
        guardedPage
        .confirmationDialog("Поделиться", isPresented: $sharing) {
            Button("Отправить ссылку") { shareLink() }
            if FollowSource.key(nav.web.url) != nil {
                Button("Проверить изменения в списке") {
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
    }

    var body: some View {
        content
        .onAppear {
            nav.drafts.chats = chats
            nav.drafts.access = access
            nav.drafts.active = phase == .active
            tick(.now)
            if options.liveTimer && !ended {
                do { try nav.liveTimer.show(end: visibleEnd) }
                catch { notice = "Не удалось показать таймер на экране блокировки" }
            }
        }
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
            nav.drafts.active = value == .active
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
                Group {
                    if let report = source.report { ReportView(report: report, canSave: true) }
                    else { NamesResult(id: source.id, captured: source.names, previous: FollowComparison.saved[source.id]) }
                }.toolbar { Button("Готово") { comparison = nil } }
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
