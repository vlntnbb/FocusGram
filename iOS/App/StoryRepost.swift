import SwiftUI
import WebKit

/// Only reconstruct known Instagram destinations. Never share a Direct URL via the share sheet.
enum StoryRepost: Equatable {
    case thread(String)
    case story(String, String?)

    static func target(_ url: URL?, thread: String?, covered: Bool, options: Options) -> StoryRepost? {
        guard !covered, !options.stories, !options.minimal,
              let url, url.scheme == "https", ["instagram.com", "www.instagram.com"].contains(url.host),
              url.user == nil, url.password == nil, url.port == nil,
              let path = URLComponents(url: url, resolvingAgainstBaseURL: false)?.percentEncodedPath,
              !path.contains("%"), !path.contains("//") else { return nil }
        let parts = path.split(separator: "/").map(String.init)
        if parts.first == "direct", !options.hideDirect, let thread, thread != "inbox",
           thread.range(of: #"^[a-zA-Z0-9_-]{1,80}$"#, options: .regularExpression) != nil,
           parts == ["direct","t",thread] || parts == ["direct","inbox"] || parts == ["direct"] {
            return .thread(thread)
        }
        guard parts.first == "stories", (2...3).contains(parts.count),
              !["highlights","archive","create","location","tags",".",".."].contains(parts[1].lowercased()),
              parts[1].range(of: #"^[a-zA-Z0-9._]{1,30}$"#, options: .regularExpression) != nil else { return nil }
        if parts.count == 2 { return .story(parts[1], nil) }
        guard parts[2].range(of: #"^[0-9]{1,32}$"#, options: .regularExpression) != nil else { return nil }
        return .story(parts[1], parts[2])
    }

    var link: URL {
        let path: String
        switch self {
        case .thread(let id): path = "/direct/t/\(id)/"
        case .story(let name, let id): path = "/stories/\(name)/" + (id.map { $0 + "/" } ?? "")
        }
        return URL(string: "https://www.instagram.com" + path)!
    }

    var isChat: Bool {
        if case .thread = self { return true }
        return false
    }

    @MainActor
    func isCurrent(in web: WKWebView) async -> Bool {
        guard let page = web.url else { return false }
        var thread = ChatAccess.route(page)
        if thread == "inbox" {
            thread = try? await web.callAsyncJavaScript("return window.focusGramThread?.() ?? ''",
                arguments: [:], in: nil, contentWorld: .defaultClient) as? String
        }
        return page == web.url && Self.target(page, thread: thread, covered: false, options: Options()) == self
    }

    @MainActor
    static func inspect(_ web: WKWebView, highlight: Bool = false) async -> String? {
        try? await web.callAsyncJavaScript("return window.focusGramRepost?.(highlight)",
            arguments: ["highlight":highlight], in: nil, contentWorld: .defaultClient) as? String
    }
}

struct RepostControl: View {
    let target: StoryRepost
    let web: WKWebView
    let expanded: Bool
    let allowed: () -> Bool
    let collapse: () -> Void
    @Environment(\.scenePhase) private var phase
    @State private var mention = false
    @State private var hidden = false
    @State private var busy = false
    @State private var error: String?

    var body: some View {
        VStack(spacing: 0) {
            if expanded || (mention && !hidden) {
                HStack(spacing: 0) {
                    Button(action: handoff) {
                        Label("Репост в Instagram", systemImage: "arrow.up.right.square")
                            .font(.subheadline.weight(.semibold))
                            .padding(.leading, 14).padding(.trailing, expanded ? 14 : 0)
                            .frame(minHeight: 44).contentShape(Rectangle())
                    }
                    .accessibilityHint(target.isChat ? "Открыть эту переписку в Instagram" : "Открыть эту историю в Instagram")
                    .disabled(busy)
                    if !expanded {
                        Button { hidden = true } label: {
                            Image(systemName: "xmark").font(.caption.bold()).frame(width: 44, height: 44)
                        }.accessibilityLabel("Скрыть подсказку в этом чате")
                    }
                }
                .foregroundStyle(accent)
                .background(.black.opacity(0.92), in: Capsule())
                .overlay(Capsule().stroke(.white.opacity(0.18), lineWidth: 0.75))
                .padding(.top, 4)
            }
        }
        .task(id: phase) {
            guard phase == .active, target.isChat, !hidden else { return }
            while !Task.isCancelled && !hidden {
                let state = await StoryRepost.inspect(web)
                guard !Task.isCancelled, allowed() else { return }
                mention = state == "mention"
                do { try await Task.sleep(for: .seconds(1)) } catch { return }
            }
        }
        .task(id: expanded) {
            if expanded && allowed() { _ = await StoryRepost.inspect(web, highlight: true) }
        }
        .alert("Не удалось открыть Instagram", isPresented: Binding(
            get: { error != nil }, set: { if !$0 { error = nil } }
        )) {
            Button("Понятно") {}
        } message: { Text(error ?? "") }
    }

    private func handoff() {
        guard !busy, allowed(), phase == .active else { return }
        busy = true
        Task {
            defer { busy = false }
            guard await target.isCurrent(in: web), allowed(), phase == .active else { return }
            // Do not fall through to Safari or copy any chat link to the pasteboard.
            if await UIApplication.shared.open(target.link, options: [.universalLinksOnly: true]) {
                collapse()
            } else {
                error = "Открой приложение Instagram вручную. В Direct найди сообщение с отметкой и нажми «Добавить в свою историю». Если кнопки нет, проверь, доступна ли история и разрешил ли автор репост."
            }
        }
    }
}
