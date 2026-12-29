import SwiftUI
import UserNotifications

struct FocusSettings: View {
    @Binding var options: Options
    @Binding var feed: Bool
    @Binding var reels: Bool
    @Binding var explore: Bool
    @Binding var mono: Bool
    @ObservedObject var activity: Activity
    @EnvironmentObject private var access: Access
    @State private var denied = false
    @StateObject private var chats = ChatAccess()

    private func time(_ minutes: Binding<Int>) -> Binding<Date> {
        Binding(get: {
            Calendar.current.date(bySettingHour: minutes.wrappedValue / 60,
                                  minute: minutes.wrappedValue % 60, second: 0, of: .now) ?? .now
        }, set: {
            minutes.wrappedValue = Calendar.current.component(.hour, from: $0) * 60 + Calendar.current.component(.minute, from: $0)
        })
    }

    private func picker(_ name: String, _ value: Binding<Int>, _ choices: [Int], _ unit: String = "мин") -> some View {
        Picker(name, selection: value) {
            Text("Выкл.").tag(0)
            ForEach(choices, id: \.self) { i in Text("\(i) \(unit)").tag(i) }
        }
    }

    private var limits: some View {
        Form {
            Section {
                picker("На день", $options.daily, [5, 10, 15, 20, 30, 45, 60, 90, 120, 180])
                picker("Reels в день", $options.reelLimit, Array(1...30))
                picker("Reels за сеанс", $options.reelSession, Array(1...30))
                picker("Между сеансами", $options.cooldown, [1, 3, 5, 10, 15, 30, 60])
            } footer: {
                Text("Дневные лимиты сбрасываются в полночь. При исчерпании лимита Reels остальные разделы останутся доступны.")
            }
            Section("Перед входом") {
                picker("Дыхательная пауза", $options.breathing, [5, 10, 15, 20, 30, 60], "с")
                picker("Набрать слова", $options.words, [1, 3, 5, 10], "шт.")
            }
            Section {
                Toggle("Таймер на экране блокировки", isOn: $options.liveTimer)
                Toggle("Напоминать каждые 5 минут", isOn: $options.reminders)
                Toggle("Уведомить об окончании", isOn: Binding(get: { options.notifyEnd }, set: { enabled in
                    if !enabled { options.notifyEnd = false; Reminders.cancel(); return }
                    Task {
                        let ok = try? await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound])
                        options.notifyEnd = ok == true
                        denied = !options.notifyEnd
                    }
                }))
            } footer: {
                Text("Напоминания видны в FocusGram. Уведомление об окончании приходит, если приложение в фоне.")
            }
        }.navigationTitle("Время и паузы")
            .alert("Разреши уведомления FocusGram в настройках iPhone", isPresented: $denied) { Button("Готово") {} }
    }

    private var content: some View {
        Form {
            Section {
                Toggle("Минимальный режим", isOn: $options.minimal)
            } footer: {
                Text("Скрывает ленту, истории, Reels и Explore. Личные настройки разделов сохранятся.")
            }
            Section("Скрыть разделы") {
                Toggle("Лента", isOn: $feed).disabled(options.direct)
                Toggle("Direct", isOn: $options.direct).disabled(feed)
                Toggle("Истории", isOn: $options.stories)
                Toggle("Reels", isOn: $reels)
                Toggle("Explore", isOn: $explore)
                Toggle("Магазин", isOn: $options.shop)
            }.disabled(options.minimal)
            Section("Скрыть детали") {
                Toggle("Количество лайков", isOn: $options.likes)
                Toggle("Число подписчиков и подписок", isOn: $options.followers)
                Toggle("Заметки в Direct", isOn: $options.notes)
            }
            Section {
                Toggle("Посты в ленте", isOn: $options.blurFeed).disabled(feed)
                Toggle("Сетка Explore", isOn: $options.blurExplore).disabled(explore)
                Toggle("Видео Reels", isOn: $options.blurReels).disabled(reels)
                Picker("Показывать", selection: $options.hold) {
                    Text("По касанию").tag(false)
                    Text("Пока держу").tag(true)
                }
            } header: { Text("Размытие") } footer: {
                Text("Коснись размытого фото или видео, чтобы посмотреть его. Для открытия ссылки нажми ещё раз.")
            }.disabled(options.minimal)
            Section {
                Toggle("Поиск по историям и зрителям", isOn: $options.storySearch).disabled(options.minimal || options.stories)
                Toggle("Без листания Reels из Direct", isOn: $options.singleReel).disabled(reels || options.minimal)
                Toggle("Сохранять историю Reels", isOn: $options.history)
                    .onChange(of: options.history) { _, enabled in if !enabled { activity.clearHistory() } }
            } footer: {
                Text("Поиск работает по загруженным историям и именам зрителей. В статистике сохраняются до 1000 ссылок на ролики. Отключение истории удалит ссылки.")
            }
        }.navigationTitle("Разделы и фильтры")
    }

    private var privacy: some View {
        Form {
            Section {
                Toggle("Блокировка FocusGram", isOn: Binding(get: { access.required }, set: { access.authenticate(enable: $0) }))
                    .disabled(access.busy)
                NavigationLink("PIN приложения") { PINSettings(scope: .app) }
            } footer: {
                Text("После ухода в фон окно Instagram закроется. Для входа подойдёт PIN приложения, Face ID, Touch ID или код iPhone.")
            }
            Section {
                Toggle("Блокировка всего Direct", isOn: Binding(get: { chats.all }, set: { _ in chats.toggleInbox() }))
                    .disabled(chats.busy)
                NavigationLink("PIN Direct") { PINSettings(scope: .direct) }
                if !chats.conversations.isEmpty {
                    Button("Снять блокировку с чатов (\(chats.conversations.count))") { chats.clear() }
                }
                if chats.failure { Text("Доступ не подтверждён").foregroundStyle(.secondary) }
            } footer: {
                Text("Для отдельного чата открой его и нажми замок в меню таймера. Блокировка скрывает экран чата по его адресу. Распознанные строки закрытых чатов маскируются в списке.")
            }
            Section {
                Toggle("Уведомления Direct", isOn: Binding(get: { options.dmAlerts }, set: { enabled in
                    if !enabled {
                        options.dmAlerts = false
                        InboxRefresh.schedule(enabled: false)
                        return
                    }
                    Task {
                        let ok = try? await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound])
                        options.dmAlerts = ok == true
                        denied = !options.dmAlerts
                        InboxRefresh.schedule(enabled: options.dmAlerts)
                    }
                })).disabled(options.hideDirect && !options.dmAlerts)
                if options.dmAlerts {
                    Toggle("Текст сообщения в уведомлении", isOn: $options.dmPreview)
                        .disabled(access.required || chats.all || !chats.conversations.isEmpty)
                        .onChange(of: options.dmPreview) { _, show in
                            if !show { InboxRefresh.clearNotification() }
                        }
                }
            } footer: {
                Text("Когда iOS разрешит фоновое обновление, FocusGram проверит список Direct в WebKit. Первая проверка запоминает состояние. Уведомления могут запаздывать. Текст может появиться на экране блокировки. При любой блокировке в FocusGram текст скрыт.")
            }
            Section {
                Toggle("Очищать ссылки", isOn: $options.cleanLinks)
                Toggle("Файлы в Direct", isOn: $options.documents)
                Toggle("Сохранение медиа", isOn: $options.saveMedia)
            } footer: {
                Text("При открытии внешних ссылок и отправке из меню таймера удаляются метки igsh, fbclid и utm. Для вложений можно выбрать документы. Приём файлов зависит от Instagram. Для сохранения открытого фото или видео нажми «Поделиться» в меню таймера. Поддерживаются доступные файлы и экспортируемые видео до 100 МБ.")
            }
            Section {
                Toggle("Просмотр историй", isOn: $options.hideSeen)
                Toggle("Прочтение в Direct", isOn: $options.hideRead)
                Toggle("Набор текста", isOn: $options.hideTyping)
            } header: { Text("Блокировать отправку отметок") } footer: {
                Text("Экспериментально. Блокируются известные запросы сайта. Через другие каналы Instagram всё ещё может показать просмотр, прочтение или набор текста.")
            }
        }.navigationTitle("Конфиденциальность")
            .alert("Разреши уведомления FocusGram в настройках iPhone", isPresented: $denied) { Button("Готово") {} }
            .alert("Проверка не пройдена", isPresented: $access.failure) { Button("Готово") {} }
    }

    var body: some View {
        Section {
            NavigationLink { limits } label: { Label("Время и паузы", systemImage: "hourglass") }
            NavigationLink { content } label: { Label("Разделы и фильтры", systemImage: "eye.slash") }
            NavigationLink { privacy } label: { Label("Конфиденциальность", systemImage: "lock") }
            Picker("Основная кнопка", selection: $options.start) {
                ForEach(StartPage.allCases, id: \.self) { item in Text(item.rawValue).tag(item) }
            }.disabled(feed || options.direct || options.minimal)
        }
        Section {
            Toggle("Чёрно-белый режим", isOn: $mono)
            Toggle("По расписанию", isOn: $options.scheduled).disabled(mono)
            if options.scheduled && !mono {
                DatePicker("С", selection: time($options.from), displayedComponents: .hourAndMinute)
                DatePicker("До", selection: time($options.until), displayedComponents: .hourAndMinute)
                ForEach($options.periods) { $period in
                    HStack {
                        Toggle("Активен", isOn: $period.enabled).labelsHidden().fixedSize()
                        DatePicker("С", selection: time($period.from), displayedComponents: .hourAndMinute).labelsHidden()
                        Text("-")
                        DatePicker("До", selection: time($period.until), displayedComponents: .hourAndMinute).labelsHidden()
                        Spacer()
                        Button(role: .destructive) { let key = period.id; options.periods.removeAll { $0.id == key } }
                            label: { Image(systemName: "minus.circle") }.buttonStyle(.borderless).accessibilityLabel("Удалить интервал")
                    }
                }
                Button("Добавить интервал") { options.periods.append(GrayPeriod()) }
            }
        } footer: {
            if mono { Text("Чёрно-белый режим включён на весь сеанс.") }
            else if options.scheduled && options.from == options.until { Text("Выбери разное время начала и окончания.") }
        }
        Section("Инструменты") {
            Toggle("Поворот экрана", isOn: $options.rotation)
                .onChange(of: options.rotation) { _, enabled in
                    for case let scene as UIWindowScene in UIApplication.shared.connectedScenes {
                        scene.keyWindow?.rootViewController?.setNeedsUpdateOfSupportedInterfaceOrientations()
                        scene.requestGeometryUpdate(.iOS(interfaceOrientations: enabled ? .allButUpsideDown : .portrait))
                    }
                }
            Toggle("Шрифты в редакторе Instagram", isOn: $options.bioFonts)
            Toggle("Учитывать страницы подписок", isOn: $options.trackLists)
            if UIApplication.shared.supportsAlternateIcons { IconPicker() }
            NavigationLink("Отчёты о подписках") { SavedReports() }
            NavigationLink("Сравнить списки подписок") { FollowComparison() }
            NavigationLink("Шрифты для профиля") { BioStyles() }
            NavigationLink("Как пользоваться") { Guide() }
        }
    }
}

struct StartGate: View {
    let options: Options
    let proceed: () -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var seconds = 0
    @State private var answer = ""
    @State private var phrase = ""
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        NavigationStack {
            VStack(spacing: 24) {
                if seconds > 0 {
                    let inhale = (options.breathing - seconds) % 8 < 4
                    ZStack {
                        Circle().fill(accent.opacity(0.18)).frame(width: 200, height: 200)
                            .scaleEffect(inhale || reduceMotion ? 1 : 0.6)
                            .animation(reduceMotion ? nil : .easeInOut(duration: 4), value: inhale)
                        Text("\(seconds)").font(.largeTitle.monospacedDigit())
                    }
                    Text(inhale ? "Вдох" : "Выдох").font(.title2.bold())
                } else if options.words > 0 {
                    Text("Набери слова перед входом").font(.headline)
                    Text(phrase).font(.title3).multilineTextAlignment(.center)
                    TextField("Введи слова", text: $answer, axis: .vertical)
                        .textInputAutocapitalization(.never).autocorrectionDisabled().textFieldStyle(.roundedBorder)
                    Button("Продолжить", action: proceed).buttonStyle(.borderedProminent).foregroundStyle(.black)
                        .disabled(phrase.isEmpty || answer.lowercased().split(whereSeparator: \.isWhitespace).joined(separator: " ") != phrase)
                }
            }.padding(24)
                .toolbar { Button("Отмена") { dismiss() } }
        }.task {
            phrase = ["пауза", "время", "мысль", "цель", "фокус", "мера", "вдох", "внимание", "выбор", "покой"]
                .shuffled().prefix(options.words).joined(separator: " ")
            seconds = options.breathing
            while seconds > 0 {
                do { try await Task.sleep(for: .seconds(1)) } catch { return }
                seconds -= 1
            }
            if options.words == 0 && !Task.isCancelled { proceed() }
        }
    }
}

private struct IconPicker: View {
    @State private var selection = UIApplication.shared.alternateIconName ?? ""
    @State private var failed = false
    var body: some View {
        Picker("Значок приложения", selection: Binding(get: { selection }, set: { name in
            UIApplication.shared.setAlternateIconName(name.isEmpty ? nil : name) { error in
                DispatchQueue.main.async {
                    selection = UIApplication.shared.alternateIconName ?? ""
                    failed = error != nil
                }
            }
        })) {
            Text("FocusGram").tag("")
            Text("Абстракция").tag("Abstract")
            Text("Лес").tag("Forest")
            Text("Металл").tag("Metal")
            Text("Золото").tag("Golden")
            Text("Эскиз").tag("Scribble")
            Text("Контур").tag("Redesign")
        }.alert("Не удалось сменить значок", isPresented: $failed) { Button("Готово") {} }
    }
}
