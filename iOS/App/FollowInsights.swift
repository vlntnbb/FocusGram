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
    var unchanged: Bool { added.isEmpty && removed.isEmpty && renamed.isEmpty }
    var summary: String {
        unchanged ? "Изменений нет" : "Добавились \(added.count) · Исчезли \(removed.count) · Сменили имя \(renamed.count)"
    }
}

struct FollowReport: Codable, Identifiable {
    let route: String
    let date: Date
    let page: FollowPage
    let changes: ChangeSet?
    var previousDate: Date? = nil
    var id: String { page.target + (route.hasSuffix("/following") ? ".following" : ".followers") }
    var name: String { FollowSource.displayName(route) }
    static func dateText(_ date: Date) -> String {
        date.formatted(.dateTime.day().month(.abbreviated).year().hour().minute().locale(Locale(identifier: "ru_RU")))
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
        guard page.complete, page.valid, FollowSource.isRoute(route) else { throw CocoaError(.fileWriteUnknown) }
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
    var reopen: (() -> Void)? = nil
    @State private var saved = false
    @State private var failed = false
    @State private var search = ""
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        List {
            Section {
                Text(report.name).font(.headline)
                LabeledContent("Загружено", value: "\(report.page.users.count)" + (report.page.total.map { " из \($0)" } ?? ""))
                Text(FollowReport.dateText(report.date)).font(.footnote).foregroundStyle(.secondary)
                if !report.page.complete {
                    Text("Список ещё не полный. Пролистай до конца без поиска и фильтров. Сохранённые данные останутся на месте.")
                    Button("Продолжить просмотр") { dismiss() }
                } else {
                    if let changes = report.changes {
                        if let previous = report.previousDate {
                            Text("Сравнение со списком от " + FollowReport.dateText(previous))
                                .font(.subheadline).foregroundStyle(.secondary)
                        }
                        Text(changes.summary).font(.subheadline.bold()).foregroundStyle(accent)
                    } else {
                        Text(canSave && !saved ? "Сохрани список сейчас. При следующей проверке этого же списка увидишь, кто добавился или исчез." :
                             "Первый список сохранён. Открой его в Instagram ещё раз, чтобы увидеть изменения.")
                    }
                    if canSave {
                        Button(saved ? "Список сохранён" : report.changes == nil ? "Сохранить первый список" : "Обновить сохранённый список") {
                            do { try report.save(); saved = true } catch { failed = true }
                        }.disabled(saved)
                    } else if let reopen, FollowSource.isRoute(report.route) {
                        Button("Проверить ещё раз", action: reopen)
                    }
                }
            } footer: {
                if canSave && !saved && report.page.complete && report.changes != nil {
                    Text("После обновления следующий результат будет сравниваться с этим списком.")
                }
            }
            if let changes = report.changes {
                FollowRows(title: "Добавились", names: changes.added, query: search)
                FollowRows(title: "Исчезли из списка", names: changes.removed, query: search)
                FollowRows(title: "Сменили имя", names: changes.renamed, query: search)
            }
            FollowRows(title: "Все аккаунты", names: report.page.users.values.sorted(), query: search)
        }.navigationTitle(report.changes == nil ? "Список аккаунтов" : "Изменения")
            .navigationBarTitleDisplayMode(.inline).searchable(text: $search, prompt: "Найти аккаунт")
            .alert("Не удалось сохранить список", isPresented: $failed) { Button("Готово") {} }
    }
}
