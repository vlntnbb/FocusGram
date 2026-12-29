import SwiftUI

struct FollowPage: Codable {
    let target: String
    let users: [String: String]
    let complete: Bool
    let total: Int?

    var valid: Bool {
        guard target.range(of: "^[0-9]{1,30}$", options: .regularExpression) != nil,
              users.count <= 100_000, !complete || total == nil || total == users.count else { return false }
        let digits = CharacterSet(charactersIn: "0123456789")
        let letters = CharacterSet(charactersIn: "0123456789abcdefghijklmnopqrstuvwxyz._")
        return users.allSatisfy { id, name in
            (1...30).contains(id.count) && id.rangeOfCharacter(from: digits.inverted) == nil &&
            (1...30).contains(name.count) && name.rangeOfCharacter(from: letters.inverted) == nil
        }
    }

    func compare(to old: FollowPage?) -> ChangeSet? {
        guard let old, target == old.target, complete && old.complete else { return nil }
        let prior = Set(old.users.keys)
        let now = Set(users.keys)
        return ChangeSet(added: now.subtracting(prior).compactMap { users[$0] }.sorted(),
                         removed: prior.subtracting(now).compactMap { old.users[$0] }.sorted(),
                         renamed: prior.intersection(now).compactMap { id -> String? in
            guard let from = old.users[id], let to = users[id], from != to else { return nil }
            return "@\(from) → @\(to)"
        }.sorted())
    }
}

struct ChangeSet: Codable {
    let added, removed, renamed: [String]
}

struct FollowReport: Codable, Identifiable {
    let route: String
    let date: Date
    let page: FollowPage
    let changes: ChangeSet?
    var id: String { page.target + (route.hasSuffix("/following") ? ".following" : ".followers") }
    var name: String {
        let handle = route.split(separator: "/").first ?? ""
        return "@" + handle + (route.hasSuffix("/following") ? " · Подписки" : " · Подписчики")
    }

    static var folder: URL {
        URL.applicationSupportDirectory.appending(path: "FollowReports", directoryHint: .isDirectory)
    }

    static func saved() -> [FollowReport] {
        let urls = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
        return urls.compactMap { try? JSONDecoder().decode(Self.self, from: Data(contentsOf: $0)) }
            .sorted { $0.date > $1.date }
    }

    func save() throws {
        guard page.complete, page.valid else { throw CocoaError(.fileWriteUnknown) }
        var dir = Self.folder
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try dir.setResourceValues(values)
        try JSONEncoder().encode(self).write(to: dir.appending(path: id), options: [.atomic, .completeFileProtection])
    }
}

struct ReportView: View {
    let report: FollowReport
    let canSave: Bool
    @State private var saved = false
    @State private var failed = false
    @State private var search = ""

    var body: some View {
        List {
            Section {
                Text(report.name).font(.headline)
                Text(report.date.formatted()).font(.footnote).foregroundStyle(.secondary)
                LabeledContent("Загружено", value: "\(report.page.users.count)" + (report.page.total.map { " из \($0)" } ?? ""))
                if !report.page.complete {
                    Text("Список неполный. Закрой это окно и пролистай список до конца. Сравнение и замена сохранённых данных пока недоступны.")
                } else if canSave {
                    Button(saved ? "Сохранено" : "Сохранить список и отчёт на iPhone") {
                        do { try report.save(); saved = true } catch { failed = true }
                    }.disabled(saved)
                    if report.changes == nil { Text("При следующей проверке можно будет увидеть изменения.") }
                }
            } footer: {
                if canSave && report.page.complete { Text("Сохранение заменит предыдущий снимок для этого аккаунта и типа списка.") }
            }
            if let changes = report.changes {
                results("Добавились", changes.added)
                results("Исчезли", changes.removed)
                results("Сменили имя", changes.renamed)
            }
            results("Все", report.page.users.values.sorted())
        }.navigationTitle("Изменения").searchable(text: $search, prompt: "Поиск по имени")
            .alert("Не удалось сохранить список", isPresented: $failed) { Button("Готово") {} }
    }

    private func results(_ title: String, _ names: [String]) -> some View {
        Section("\(title) · \(names.count)") {
            ForEach(names.filter { search.isEmpty || $0.localizedCaseInsensitiveContains(search) }, id: \.self) { Text($0) }
        }
    }
}

struct SavedReports: View {
    @State private var reports = FollowReport.saved()
    @State private var failure = false
    var body: some View {
        List {
            Section {
                ForEach(reports) { item in
                    NavigationLink { ReportView(report: item, canSave: false) } label: {
                        VStack(alignment: .leading) {
                            Text(item.name)
                            Text(item.date.formatted()).font(.caption).foregroundStyle(.secondary)
                        }
                    }
                }.onDelete { offsets in
                    for i in offsets {
                        do { try FileManager.default.removeItem(at: FollowReport.folder.appending(path: reports[i].id)) }
                        catch { failure = true }
                    }
                    reports = FollowReport.saved()
                }
            } footer: {
                Text("Включи учёт страниц, открой подписчиков или подписки в Instagram и пролистай до конца. В меню таймера нажми «Поделиться» и «Сравнить загруженные имена». Удали ненужный отчёт смахиванием влево.")
            }
        }.navigationTitle("Отчёты о подписках")
            .alert("Не удалось удалить отчёт", isPresented: $failure) { Button("Готово") {} }
    }
}
