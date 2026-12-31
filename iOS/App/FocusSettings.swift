import SwiftUI
import UserNotifications

struct FocusSettings: View {
    @Binding var options: Options
    @Binding var feed: Bool
    @Binding var reels: Bool
    @Binding var explore: Bool
    @Binding var mono: Bool
    @ObservedObject var activity: Activity
    let openList: (String) -> Void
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

    private func setting(_ title: String, _ detail: String, _ value: Binding<Bool>) -> some View {
        Toggle(isOn: value) {
            VStack(alignment: .leading, spacing: 4) {
                Text(title)
                Text(detail).font(.footnote).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }.padding(.vertical, 3)
        }.accessibilityLabel(title).accessibilityHint(detail)
    }

    private func row(_ title: String, _ icon: String, _ detail: String) -> some View {
        Label {
            VStack(alignment: .leading, spacing: 4) {
                Text(title)
                Text(detail).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }.padding(.vertical, 2)
        } icon: { Image(systemName: icon) }
    }

    private var limits: some View {
        Form {
            Section {
                picker("На день", $options.daily, [5, 10, 15, 20, 30, 45, 60, 90, 120, 180])
                picker("Reels в день", $options.reelLimit, Array(1...30))
                picker("Reels за сеанс", $options.reelSession, Array(1...30))
                picker("Перерыв после сеанса", $options.cooldown, [1, 3, 5, 10, 15, 30, 60])
            } footer: {
                Text("Дневные лимиты обнуляются в полночь. Если минуты Reels закончились, остальные разделы останутся доступны. Перерыв начнётся, даже если ты закроешь сеанс раньше.")
            }
            Section {
                picker("Дыхательная пауза", $options.breathing, [5, 10, 15, 20, 30, 60], "с")
                picker("Набрать слова", $options.words, [1, 3, 5, 10], "шт.")
            } header: { Text("Перед входом") } footer: {
                Text("Перед открытием Instagram можно сделать паузу с подсказками для вдоха и выдоха или напечатать несколько слов с экрана. Если включить оба шага, сначала будет пауза.")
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
                Text("Таймер показывает остаток времени при заблокированном экране и в Dynamic Island на совместимых моделях. Напоминания видны внутри приложения, уведомление об окончании приходит в фоне.")
            }
        }.navigationTitle("Время и паузы")
            .alert("Разреши уведомления FocusGram в настройках iPhone", isPresented: $denied) { Button("Готово") {} }
    }

    private var content: some View {
        Form {
            Section {
                Toggle("Минимальный режим", isOn: $options.minimal)
            } footer: {
                Text("Оставляет вход через Direct. Лента, истории, Reels и Explore скроются. Отключи режим, чтобы вернуть свои настройки.")
            }
            Section {
                Toggle("Лента", isOn: $feed).disabled(options.direct)
                Toggle("Direct", isOn: $options.direct).disabled(feed)
                Toggle("Истории", isOn: $options.stories)
                Toggle("Reels", isOn: $reels)
                Toggle("Explore", isOn: $explore)
                Toggle("Магазин", isOn: $options.shop)
            } header: { Text("Скрыть разделы") } footer: {
                Text("Включённый переключатель скрывает раздел в FocusGram. Ленту и Direct нельзя скрыть одновременно. Explore - страница с подборками фото и видео.")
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
                Text(options.hold
                     ? "Удерживай палец на фото или видео. Когда отпустишь, размытие вернётся."
                     : "Одно касание открывает весь пост, включая видео и все слайды карусели. Нажми ещё раз, чтобы запустить видео или перейти по ссылке.")
            }.disabled(options.minimal)
            Section {
                Toggle("Поиск по историям и зрителям", isOn: $options.storySearch).disabled(options.minimal || options.stories)
                setting("Один ролик из Direct", "Можно посмотреть присланный ролик. Переход к следующему свайпом блокируется.", $options.singleReel).disabled(reels || options.minimal)
                Toggle("Сохранять историю Reels", isOn: $options.history)
                    .onChange(of: options.history) { _, enabled in if !enabled { activity.clearHistory() } }
            } footer: {
                Text("Поиск работает по загруженным историям и именам зрителей. В статистике сохраняются до 1000 ссылок на ролики. Отключение истории удалит ссылки.")
            }
        }.navigationTitle("Разделы и фильтры")
    }

    private var privacy: some View {
        Form {
            PhotoAccessSettings()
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
            DraftSettings(enabled: $options.directDrafts)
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
                setting("Очищать ссылки", "Убирает метки отслеживания при открытии внешних ссылок и отправке из меню таймера.", $options.cleanLinks)
                setting("Файлы в Direct", "Добавляет выбор документов в переписке. Instagram может отклонить вложение.", $options.documents)
                setting("Сохранять фото и видео", "Открой пост, историю или ролик. Нажми таймер, затем «Поделиться» и «Сохранить фото или видео». Поддерживаются файлы до 100 МБ.", $options.saveMedia)
            } header: { Text("Ссылки и файлы") }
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
            NavigationLink { limits } label: {
                row("Время и паузы", "hourglass", "Лимиты, перерывы и таймер на экране блокировки")
            }.accessibilityLabel("Время и паузы")
            NavigationLink { content } label: {
                row("Разделы и фильтры", "eye.slash", "Что скрыть, размыть или оставить в Instagram")
            }.accessibilityLabel("Разделы и фильтры")
            NavigationLink { privacy } label: {
                row("Конфиденциальность", "lock", "Медиатека, PIN, черновики и уведомления Direct")
            }.accessibilityLabel("Конфиденциальность")
            NavigationLink {
                FollowCenter(enabled: $options.trackLists, open: openList)
            } label: {
                row("Подписчики и подписки", "person.2", "Кто добавился или исчез со времени последней проверки")
            }.accessibilityLabel("Подписчики и подписки")
            Picker("Основная кнопка", selection: $options.start) {
                ForEach(StartPage.allCases, id: \.self) { item in Text(item.rawValue).tag(item) }
            }.disabled(feed || options.direct || options.minimal)
        } footer: {
            Text("Основная кнопка открывает выбранный раздел с главного экрана. Если лента или Direct скрыты, откроется доступный раздел.")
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
            else { Text("По расписанию Instagram станет чёрно-белым только в заданные часы. Можно добавить несколько интервалов, в том числе через полночь.") }
        }
        Section("Инструменты") {
            Toggle("Поворот экрана", isOn: $options.rotation)
                .onChange(of: options.rotation) { _, enabled in
                    for case let scene as UIWindowScene in UIApplication.shared.connectedScenes {
                        scene.keyWindow?.rootViewController?.setNeedsUpdateOfSupportedInterfaceOrientations()
                        scene.requestGeometryUpdate(.iOS(interfaceOrientations: enabled ? .allButUpsideDown : .portrait))
                    }
                }
            setting("Шрифты в редакторе Instagram", "Добавляет кнопки над описанием профиля. Выдели латинские буквы и выбери начертание.", $options.bioFonts)
            if UIApplication.shared.supportsAlternateIcons { IconPicker() }
            NavigationLink("Стилизовать и скопировать текст") { BioStyles() }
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
