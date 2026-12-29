import SwiftUI
import WebKit

struct FollowCenter: View {
    @Binding var enabled: Bool
    let open: (String) -> Void
    @State private var reports = FollowReport.saved()
    @State private var byName = FollowComparison.saved
    @State private var failure = false

    private func start(_ route: String? = nil) {
        enabled = true
        open(route.map { "/" + $0 + "/" } ?? "/")
    }

    var body: some View {
        List {
            Section {
                Label("Узнай, кто подписался и кто исчез из списка. Можно также проверить, на кого ты подписан.", systemImage: "person.2")
                Toggle("Запоминать имена при прокрутке", isOn: $enabled)
            } footer: {
                Text("FocusGram запоминает имена, пока ты листаешь подписчиков или подписки. Список сохраняется на iPhone только по твоей команде. Фоновых проверок нет.")
            }
            Section("Как проверить") {
                Label("Открой свой профиль в Instagram. Выбери «Подписчики» или «Подписки».", systemImage: "1.circle")
                Label("Пролистай до конца. Внизу нажми кнопку с числом имён, затем «Сохранить первый список».", systemImage: "2.circle")
                Label("Позже открой тот же список и нажми кнопку снова. Изменения появятся сразу.", systemImage: "3.circle")
                Button { start() } label: {
                    Label(enabled ? "Открыть Instagram" : "Включить и открыть Instagram", systemImage: "arrow.up.right.square")
                }
            }
            if !reports.isEmpty {
                Section {
                    ForEach(reports) { item in
                        NavigationLink {
                            ReportView(report: item, canSave: false) { start(item.route) }
                        } label: {
                            VStack(alignment: .leading, spacing: 5) {
                                Text(item.name).font(.headline)
                                Text("Всего · \(item.page.users.count)   " + FollowReport.dateText(item.date))
                                    .font(.footnote).foregroundStyle(.secondary)
                                if let changes = item.changes {
                                    Text(changes.summary).font(.footnote).foregroundStyle(accent)
                                }
                            }.padding(.vertical, 3)
                        }
                    }.onDelete { offsets in
                        for i in offsets {
                            do { try FileManager.default.removeItem(at: FollowReport.folder.appending(path: reports[i].id)) }
                            catch { failure = true }
                        }
                        reports = FollowReport.saved()
                    }
                } header: { Text("Сохранённые списки") }
                  footer: { Text("Открой список для повторной проверки. Для удаления смахни строку влево.") }
            }
            if !byName.isEmpty {
                Section {
                    ForEach(byName.keys.sorted(), id: \.self) { key in
                        NavigationLink {
                            NamesResult(id: key, captured: nil, previous: byName[key]) {
                                start(key)
                            }
                        } label: {
                            Text(FollowSource.displayName(key))
                        }
                    }.onDelete { offsets in
                        let keys = byName.keys.sorted()
                        for i in offsets { FollowComparison.save(nil, for: keys[i]) }
                        byName = FollowComparison.saved
                    }
                } header: { Text("Списки по именам") }
                  footer: { Text("В этих списках полнота и переименования не подтверждены. Сюда входят и списки из прошлых версий.") }
            }
        }
        .navigationTitle("Подписчики и подписки").navigationBarTitleDisplayMode(.inline)
        .alert("Не удалось удалить список", isPresented: $failure) { Button("Готово") {} }
    }
}

struct NamesResult: View {
    let id: String
    let captured: String?
    let previous: String?
    var reopen: (() -> Void)? = nil
    @State private var saved = false
    @State private var query = ""

    var body: some View {
        let old = FollowComparison.names(previous ?? "")
        let current = FollowComparison.names(captured ?? "")
        List {
            Section {
                Text(FollowSource.displayName(id)).font(.headline)
                Text("Instagram не подтвердил полноту списка. Сравнение учитывает только загруженные имена. Имя могло измениться или ещё не попасть в список.")
                    .font(.subheadline).foregroundStyle(.secondary)
                if captured != nil {
                    LabeledContent("Загружено имён", value: "\(current.count)")
                    if old.isEmpty && saved {
                        Text("При следующей проверке этого списка увидишь изменения.")
                    } else if old.isEmpty {
                        Text("Сохрани список сейчас. При следующей проверке изменения появятся здесь.")
                    } else if old == current {
                        Label("В загруженных именах нет изменений", systemImage: "checkmark.circle")
                    }
                    Button(saved ? "Список сохранён" : old.isEmpty ? "Сохранить первый список" : "Обновить список по именам") {
                        FollowComparison.save(current.sorted().joined(separator: " "), for: id)
                        saved = true
                    }.disabled(saved || current.isEmpty)
                } else if let reopen, FollowSource.isRoute(id) {
                    Button("Проверить ещё раз", action: reopen)
                }
            } footer: {
                if captured != nil { Text("Эта копия хранится отдельно от полных списков. Сохраняй её после прокрутки до конца.") }
            }
            if captured != nil && !old.isEmpty && old != current {
                FollowRows(title: "Только сейчас", names: current.subtracting(old).sorted(), query: query)
                FollowRows(title: "Только раньше", names: old.subtracting(current).sorted(), query: query)
            }
            FollowRows(title: "Все имена", names: (captured == nil ? old : current).sorted(), query: query)
        }
        .navigationTitle("По именам").navigationBarTitleDisplayMode(.inline)
        .searchable(text: $query, prompt: "Найти аккаунт")
    }
}

struct FollowRows: View {
    let title: String
    let names: [String]
    let query: String

    var body: some View {
        let filter = query.trimmingCharacters(in: CharacterSet(charactersIn: "@ "))
        let matches = filter.isEmpty ? names : names.filter { $0.localizedCaseInsensitiveContains(filter) }
        if !matches.isEmpty {
            Section("\(title) · \(matches.count)") {
                ForEach(matches.indices, id: \.self) { index in
                    let name = matches[index]
                    Text(verbatim: name.hasPrefix("@") ? name : "@" + name)
                }
            }
        }
    }
}

/// A short action on the list itself, independent of the Share menu.
struct FollowButton: View {
    let web: WKWebView
    let route: String
    let show: (FollowSource) -> Void
    @State private var count = 0
    @State private var total: Int?
    @State private var complete = false
    @State private var loading = false
    @State private var hidden = false

    private var progress: String {
        if let total { return "\(count) из \(total)" }
        return "\(count)"
    }

    var body: some View {
        if !hidden {
            HStack(spacing: 0) {
                Button {
                    loading = true
                    Task {
                        defer { loading = false }
                        if let source = await FollowSource.load(web), source.id == route { show(source) }
                    }
                } label: {
                    Label(complete || count > 0 ? "Проверить · " + progress : "Листай список до конца",
                          systemImage: complete ? "checkmark.circle.fill" : "person.2")
                        .font(.subheadline.weight(.semibold)).foregroundStyle(accent)
                        .padding(.leading, 14).frame(minHeight: 44)
                }.disabled(loading || count == 0 && !complete)
                Button { hidden = true } label: {
                    Image(systemName: "xmark").font(.caption.bold()).frame(width: 44, height: 44).contentShape(Rectangle())
                }.foregroundStyle(.white).accessibilityLabel("Скрыть до выхода из списка")
            }
            .background(.black.opacity(0.9), in: Capsule())
            .overlay(Capsule().stroke(.white.opacity(0.16)))
            .padding(.bottom, 60)
            .task(id: route) {
                while !Task.isCancelled && FollowSource.key(web.url) == route {
                    let info = await FollowSource.progress(web)
                    guard !Task.isCancelled else { return }
                    count = info.count
                    total = info.total
                    complete = info.complete
                    do { try await Task.sleep(for: .milliseconds(700)) } catch { return }
                }
            }
        }
    }
}
