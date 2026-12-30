import SwiftUI
import WebKit

struct FollowSource: Identifiable {
    let id: String
    let names: String
    var report: FollowReport? = nil

    static func isRoute(_ id: String) -> Bool {
        guard id.range(of: #"^[a-z0-9._]{1,30}/(following|followers)$"#, options: .regularExpression) != nil,
              let name = id.split(separator: "/").first else { return false }
        return !["direct", "accounts", "login", "challenge", ".", ".."].contains(name)
    }

    static func key(_ url: URL?) -> String? {
        guard let url, url.scheme == "https", ["www.instagram.com", "instagram.com"].contains(url.host),
              url.user == nil, url.password == nil, url.port == nil,
              url.pathComponents.count == 3 else { return nil }
        let id = url.pathComponents.dropFirst().joined(separator: "/").lowercased()
        return isRoute(id) ? id : nil
    }

    static func displayName(_ id: String) -> String {
        guard isRoute(id), let handle = id.split(separator: "/").first else { return id }
        return "@" + handle + (id.hasSuffix("/following") ? " · Подписки" : " · Подписчики")
    }

    @MainActor
    static func progress(_ web: WKWebView) async -> (count: Int, total: Int?, complete: Bool) {
        guard let route = key(web.url) else { return (0, nil, false) }
        if let counts = try? await web.evaluateJavaScript("window.__fgListProgress?.() ?? null") as? [Int],
           counts.count == 3, key(web.url) == route {
            return (counts[0], counts[1] < 0 ? nil : counts[1], counts[2] == 1)
        }
        let count = try? await web.callAsyncJavaScript("return window.focusGramNames?.(true) ?? 0", arguments: [:],
                                                       in: nil, contentWorld: .defaultClient) as? Int
        return (count ?? 0, nil, false)
    }

    @MainActor
    static func load(_ web: WKWebView) async -> FollowSource? {
        guard let id = key(web.url) else { return nil }
        if let payload = try? await web.evaluateJavaScript("window.__fgListSnapshot?.() ?? null") as? String,
           let page = try? JSONDecoder().decode(FollowPage.self, from: Data(payload.utf8)), page.valid,
           key(web.url) == id {
            let previous = FollowReport.saved().first {
                $0.page.target == page.target && $0.route.hasSuffix("/following") == id.hasSuffix("/following")
            }
            let report = FollowReport(route: id, date: .now, page: page, changes: page.compare(to: previous?.page), previousDate: previous?.date)
            return FollowSource(id: id, names: "", report: report)
        }
        let query = "return window.focusGramNames?.(false) ?? []"
        guard let users = try? await web.callAsyncJavaScript(query, arguments: [:], in: nil, contentWorld: .defaultClient) as? [String],
              key(web.url) == id, !users.isEmpty else { return nil }
        return FollowSource(id: id, names: users.sorted().joined(separator: " "))
    }
}

enum FollowComparison {
    static let key = "savedFollowLists"
    static var saved: [String: String] {
        UserDefaults.standard.dictionary(forKey: key) as? [String: String] ?? [:]
    }

    static func names(_ text: String) -> Set<String> {
        Set(text.lowercased().split { $0.isWhitespace || $0 == "," || $0 == ";" }
            .map { $0.trimmingCharacters(in: CharacterSet(charactersIn: "@")) }
            .filter { $0.range(of: #"^[a-z0-9._]{1,30}$"#, options: .regularExpression) != nil })
    }

    static func save(_ names: String?, for id: String) {
        var lists = saved
        lists[id] = names
        UserDefaults.standard.set(lists, forKey: key)
    }
}

struct BioStyles: View {
    @State private var bio = ""
    @State private var copied: Int?
    private let styles = [("Жирный", 0x1D400), ("Курсив", 0x1D468), ("Без засечек", 0x1D5A0), ("Моноширинный", 0x1D670)]

    private func render(_ offset: Int) -> String {
        String(bio.unicodeScalars.map { scalar in
            let code = Int(scalar.value)
            switch code {
            case 65...90: return Character(UnicodeScalar(offset + code - 65)!)
            case 97...122: return Character(UnicodeScalar(offset + 26 + code - 97)!)
            default: return Character(scalar)
            }
        })
    }

    var body: some View {
        Form {
            Section {
                TextField("Текст профиля", text: $bio, axis: .vertical).onChange(of: bio) { copied = nil }
            } footer: { Text("Стили меняют латинские буквы. Нажми на вариант, чтобы скопировать.") }
            if !bio.isEmpty {
                ForEach(styles, id: \.1) { name, base in
                    let result = render(base)
                    Button {
                        UIPasteboard.general.string = result
                        copied = base
                    } label: {
                        HStack {
                            VStack(alignment: .leading, spacing: 6) {
                                Text(name).font(.caption).foregroundStyle(.secondary)
                                Text(result).foregroundStyle(.primary)
                            }
                            Spacer()
                            Image(systemName: copied == base ? "checkmark" : "doc.on.doc")
                        }
                    }
                }
            }
        }.navigationTitle("Шрифты для профиля")
    }
}

struct Guide: View {
    var body: some View {
        List {
            Label("Нажми на круг с минутами, чтобы выбрать от 1 до 30 минут. Быстрые варианты - под кругом.", systemImage: "timer")
            Label("Коснись таймера над Instagram, чтобы открыть меню. Перетащи таймер в сторону, если он мешает.", systemImage: "hand.draw")
            Label("Чтобы увеличить фото или видео, разведи два пальца. Сведи их, чтобы вернуть масштаб.", systemImage: "plus.magnifyingglass")
            Label("Для карусели нажми «+» в ленте, затем «Фото и видео». Отметь файлы в нужном порядке и подтверди выбор. Доступ к медиатеке можно изменить в разделе «Конфиденциальность».", systemImage: "photo.on.rectangle")
            Label("Если тебя отметили в истории, открой сообщение в Direct. Нажми «Репост в Instagram» под таймером или разверни таймер в чате или самой истории. В Instagram выбери «Добавить в свою историю». Публикацию подтверждаешь ты.", systemImage: "arrow.up.right.square")
            Label("Чтобы узнать, кто подписался, открой «Подписчики и подписки» в настройках. Первый сохранённый список станет основой сравнения.", systemImage: "person.2")
            Label("Проведи от левого края, чтобы вернуться. Потяни страницу вниз, чтобы обновить её.", systemImage: "arrow.clockwise")
            Label("Статистика доступна по значку диаграммы на главном экране. Она учитывает только время в FocusGram.", systemImage: "chart.bar")
            Label("Черновики в Direct сохраняют текст, пока ты пишешь. Чтобы продолжить после закрытия сеанса, вернись в тот же чат и коснись поля сообщения. Настройка находится в разделе «Конфиденциальность».", systemImage: "clock")
            Label("Instagram открывается в WebKit. Вход сохраняется на iPhone. Доступность функций зависит от мобильного сайта.", systemImage: "globe")
        }.navigationTitle("Как пользоваться")
    }
}
