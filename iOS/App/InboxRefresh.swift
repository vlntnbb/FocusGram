import BackgroundTasks
import UserNotifications
import WebKit
import CryptoKit

@MainActor
enum InboxRefresh {
    static let id = "io.vlntnbb.focusgram.inbox"
    private static let key = "lastUnread"

    static func schedule(enabled: Bool) {
        BGTaskScheduler.shared.cancel(taskRequestWithIdentifier: id)
        if !enabled {
            UserDefaults.standard.removeObject(forKey: key)
            clearNotification()
            return
        }
        let request = BGAppRefreshTaskRequest(identifier: id)
        request.earliestBeginDate = Date(timeIntervalSinceNow: 15 * 60)
        try? BGTaskScheduler.shared.submit(request)
    }

    static func clearNotification() {
        UNUserNotificationCenter.current().removeDeliveredNotifications(withIdentifiers: [id])
    }

    static func previewsAllowed(_ store: UserDefaults = .standard) -> Bool {
        !store.bool(forKey: "appLock") && !store.bool(forKey: "lockInbox") &&
            (store.stringArray(forKey: "lockedThreads") ?? []).isEmpty
    }

    static func fingerprint(_ rows: [String]) -> [String] {
        rows.map { Data(SHA256.hash(data: Data($0.utf8))).base64EncodedString() }
    }

    static func check() async {
        let options = Preferences().value
        guard options.dmAlerts, !options.hideDirect else { return }
        schedule(enabled: true)
        let config = WKWebViewConfiguration()
        config.mediaTypesRequiringUserActionForPlayback = .all
        var rules = Rules(feed: true, reels: true, explore: true, mono: false, options: options)
        rules.options.hideRead = true
        rules.options.hideSeen = true
        rules.options.hideTyping = true
        if let file = Bundle.main.url(forResource: "SiteTools", withExtension: "js"),
           let source = try? String(contentsOf: file, encoding: .utf8) {
            let flags = "{hideRead: true, hideSeen: true, hideTyping: true}"
            config.userContentController.addUserScript(WKUserScript(
                source: source.replacingOccurrences(of: "__SITE_OPTIONS__", with: flags),
                injectionTime: .atDocumentStart, forMainFrameOnly: true, in: .page))
        }
        do {
            if let list = try await rules.blockers() { config.userContentController.add(list) }
        } catch { return }
        let web = WKWebView(frame: CGRect(x: 0, y: 0, width: 390, height: 844), configuration: config)
        defer { web.stopLoading() }
        web.load(URLRequest(url: URL(string: "https://www.instagram.com/direct/inbox/")!))
        for _ in 0..<18 {
            do { try await Task.sleep(for: .seconds(1)) } catch { return }
            if web.isLoading { continue }
            guard ChatAccess.route(web.url) == "inbox" else { return }
            guard let rows = await unread(web) else { continue }
            guard !Task.isCancelled, Preferences().value.dmAlerts else { return }
            let old = UserDefaults.standard.stringArray(forKey: key)
            let current = fingerprint(rows)
            UserDefaults.standard.set(current, forKey: key)
            guard let old, let index = current.firstIndex(where: { !old.contains($0) }) else { return }
            let content = UNMutableNotificationContent()
            content.title = "FocusGram"
            content.body = "Новые сообщения в Direct"
            if Preferences().value.dmPreview && previewsAllowed(),
               let snippet = await preview(web, key: rows[index]), previewsAllowed(), Preferences().value.dmPreview {
                content.body = snippet
            }
            guard !Task.isCancelled, Preferences().value.dmAlerts, !Preferences().value.hideDirect else { return }
            content.sound = .default
            try? await UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: id, content: content, trigger: nil))
            return
        }
    }

    static func preview(_ web: WKWebView, key: String) async -> String? {
        let query = """
            for (const node of document.querySelectorAll('a[href^="/direct/t/"],[data-thread-id]')) {
                const row = node.closest('[role="listitem"],li') || node;
                const id = (node.pathname || node.dataset.threadId) + ':' + (row.querySelector('time')?.dateTime || '');
                if (id !== key) continue;
                const preview = row.querySelector('[data-testid="message-preview"],[data-message-preview]');
                const text = (preview || node).innerText?.trim().split(/\\s+/).join(' ');
                return text?.slice(0,100) || null;
            }
            return null;
            """
        return try? await web.callAsyncJavaScript(query, arguments: ["key": key], in: nil, contentWorld: .defaultClient) as? String
    }

    static func unread(_ web: WKWebView) async -> [String]? {
        let query = #"""
            const links = Array.from(document.querySelectorAll('a[href^="/direct/t/"],[data-thread-id]'));
            if (!links.length) return null;
            return links.flatMap(node => {
                const row = node.closest('[role="listitem"],li') || node;
                const marker = '[data-unread="true"],[aria-label*="unread" i],[aria-label*="непрочит" i]';
                if (!row.matches(marker) && !row.querySelector(marker)) return [];
                const time = row.querySelector('time')?.dateTime || '';
                return [(node.pathname || node.dataset.threadId) + ':' + time];
            });
            """#
        return try? await web.callAsyncJavaScript(query, arguments: [:], in: nil, contentWorld: .defaultClient) as? [String]
    }
}
