import SwiftUI
import WebKit

struct FollowSource: Identifiable {
    let id: String
    let names: String
    var report: FollowReport? = nil

    static func key(_ url: URL?) -> String? {
        guard let url, url.scheme == "https", ["www.instagram.com", "instagram.com"].contains(url.host),
              url.pathComponents.count == 3, ["followers", "following"].contains(url.lastPathComponent),
              !["direct", "accounts", "login", "challenge"].contains(url.pathComponents[1]) else { return nil }
        return url.pathComponents.dropFirst().joined(separator: "/").lowercased()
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
            let report = FollowReport(route: id, date: .now, page: page, changes: page.compare(to: previous?.page))
            return FollowSource(id: id, names: "", report: report)
        }
        // Only inspect links in the open list, without requesting additional pages.
        let query = #"""
            (() => {
                const list = document.querySelector('[role="dialog"]') || document.querySelector('main');
                if (!list) return [];
                const users = new Set();
                for (const link of list.querySelectorAll('a[href]')) {
                    if (link.closest('header,nav,footer,aside') || !link.getClientRects().length) continue;
                    const name = link.pathname.split('/')[1];
                    if (link.origin !== location.origin || !/^\/[a-zA-Z0-9._]{1,30}\/?$/.test(link.pathname)) continue;
                    if (link.textContent.trim().toLowerCase() === name.toLowerCase()) users.add(name);
                }
                return [...users];
            })()
            """#
        guard let users = try? await web.callAsyncJavaScript("return " + query, arguments: [:], in: nil, contentWorld: .defaultClient) as? [String],
              key(web.url) == id, !users.isEmpty else { return nil }
        return FollowSource(id: id, names: users.sorted().joined(separator: " "))
    }
}

struct FollowComparison: View {
    private static let key = "savedFollowLists"
    @State private var previous: String
    @State private var current: String
    @State private var title: String
    @State private var saved: [String: String]
    @State private var replace = false

    init(source: FollowSource? = nil) {
        let saved = UserDefaults.standard.dictionary(forKey: Self.key) as? [String: String] ?? [:]
        _saved = State(initialValue: saved)
        _title = State(initialValue: source?.id ?? "")
        _previous = State(initialValue: saved[source?.id ?? ""] ?? "")
        _current = State(initialValue: source?.names ?? "")
    }

    private func save() {
        let list = Self.names(current).sorted().joined(separator: " ")
        saved[title] = list
        UserDefaults.standard.set(saved, forKey: Self.key)
        previous = list
        current = ""
    }

    static func names(_ text: String) -> Set<String> {
        Set(text.lowercased().split { $0.isWhitespace || $0 == "," || $0 == ";" }
            .map { $0.trimmingCharacters(in: CharacterSet(charactersIn: "@")) }
            .filter { $0.range(of: #"^[a-z0-9._]{1,30}$"#, options: .regularExpression) != nil })
    }

    var body: some View {
        let old = Self.names(previous)
        let new = Self.names(current)
        Form {
            Section {
                if !saved.isEmpty {
                    Menu("Открыть сохранённый список") {
                        ForEach(saved.keys.sorted(), id: \.self) { key in
                            Button(key) { title = key; previous = saved[key] ?? "" }
                        }
                    }
                }
                TextField("Название списка", text: $title)
                TextField("Предыдущий список", text: $previous, axis: .vertical).lineLimit(1...4)
                TextField("Новый список", text: $current, axis: .vertical).lineLimit(1...4)
                Button("Сохранить новый список на iPhone") {
                    if saved[title] != nil { replace = true } else { save() }
                }.disabled(title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || new.isEmpty)
                if saved[title] != nil {
                    Button("Удалить сохранённый список", role: .destructive) {
                        saved.removeValue(forKey: title)
                        UserDefaults.standard.set(saved, forKey: Self.key)
                        previous = ""
                    }
                }
            } footer: {
                Text("Вставь имена через пробел или запятую либо открой подписки в Instagram и выбери «Сравнить» в меню таймера. Сайт может загрузить лишь часть списка. Смена имени выглядит как удаление и добавление. Сохранение заменяет предыдущий список.")
            }.autocorrectionDisabled().textInputAutocapitalization(.never)
            if !old.isEmpty && !new.isEmpty {
                Text("Сравнение по именам. Полнота списка и идентификаторы не подтверждены.")
                Section("Добавились · \(new.subtracting(old).count)") {
                    ForEach(new.subtracting(old).sorted(), id: \.self) { Text("@\($0)") }
                }
                Section("Исчезли · \(old.subtracting(new).count)") {
                    ForEach(old.subtracting(new).sorted(), id: \.self) { Text("@\($0)") }
                }
            }
        }.navigationTitle("Сравнение списков")
            .confirmationDialog("Заменить сохранённый список?", isPresented: $replace) {
                Button("Заменить", role: .destructive) { save() }
                Button("Отмена", role: .cancel) {}
            }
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
            Label("Проведи от левого края, чтобы вернуться. Потяни страницу вниз, чтобы обновить её.", systemImage: "arrow.clockwise")
            Label("Статистика доступна по значку диаграммы на главном экране. Она учитывает только время в FocusGram.", systemImage: "chart.bar")
            Label("При завершении сеанса окно закроется. Сохрани черновик заранее.", systemImage: "clock")
            Label("Instagram открывается в WebKit. Вход сохраняется на iPhone. Доступность функций зависит от мобильного сайта.", systemImage: "globe")
        }.navigationTitle("Как пользоваться")
    }
}
