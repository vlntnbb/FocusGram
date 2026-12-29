import SwiftUI

@main
struct FocusGram: App {
    var body: some Scene {
        WindowGroup { Home().tint(accent).preferredColorScheme(.dark) }
    }
}

let accent = Color(red: 0.55, green: 0.97, blue: 0.74)

struct Session: Identifiable {
    let id = UUID()
    let path: String
    let end: Date
    let rules: Rules
}

enum Recommendations: String, CaseIterable {
    case show = "Показывать"
    case pause = "Пауза на 30 дней"
    case hide = "Всегда скрывать"

    func effective(until: Date, now: Date) -> Self {
        self == .pause && now >= until ? .show : self
    }
}

struct Home: View {
    @AppStorage("minutes") private var minutes = 10
    @AppStorage("feed") private var feed = false
    @AppStorage("reels") private var reels = true
    @AppStorage("explore") private var explore = true
    @AppStorage("mono") private var mono = false
    @AppStorage("autoplay") private var autoplay = false
    @AppStorage("hideAds") private var hideAds = true
    @AppStorage("recommendations") private var recommendations: Recommendations = .hide
    @AppStorage("pauseUntil") private var pauseUntil = 0.0
    @Environment(\.scenePhase) private var phase
    @State private var session: Session?
    @State private var settings = false
    @State private var finished = false

    private var deadline: Date { Date(timeIntervalSince1970: pauseUntil) }

    private var mode: Recommendations {
        recommendations.effective(until: deadline, now: Date())
    }

    private var selection: Binding<Recommendations> {
        Binding(get: { mode }, set: { choice in
            if choice == .pause {
                pauseUntil = Date().addingTimeInterval(30 * 86400).timeIntervalSince1970
            }
            recommendations = choice
        })
    }

    private func start(direct: Bool) {
        let rules = Rules(feed: feed, reels: reels, explore: explore, mono: mono,
                          autoplay: autoplay, hideAds: hideAds, recommendations: mode == .show)
        session = Session(path: direct ? "/direct/inbox/" : rules.feedPath,
                          end: Date().addingTimeInterval(Double(minutes * 60)), rules: rules)
    }

    var body: some View {
        ZStack {
            LinearGradient(colors: [Color(red: 0.06, green: 0.2, blue: 0.18), .black],
                           startPoint: .topLeading, endPoint: .bottomTrailing).ignoresSafeArea()
            VStack(spacing: 20) {
                HStack {
                    Text("FocusGram").font(.title2.bold())
                    Spacer()
                    Button { settings = true } label: {
                        Image(systemName: "slider.horizontal.3").padding(13).background(.white.opacity(0.09), in: Circle())
                    }.accessibilityLabel("Настройки")
                }
                Spacer(minLength: 0)
                Text("Время на Instagram").font(.headline).foregroundStyle(.secondary)
                ZStack {
                    Circle().stroke(.white.opacity(0.09), lineWidth: 9)
                    Circle().trim(from: 0, to: CGFloat(minutes) / 30)
                        .stroke(accent, style: StrokeStyle(lineWidth: 9, lineCap: .round))
                        .rotationEffect(.degrees(-90)).animation(.easeOut, value: minutes)
                    VStack {
                        Text("\(minutes)").font(.system(size: 66, weight: .medium, design: .rounded))
                        Text("минут").foregroundStyle(accent)
                    }
                }.frame(maxWidth: 220, maxHeight: 220).aspectRatio(1, contentMode: .fit).padding(6)
                HStack {
                    ForEach([5, 10, 15, 30], id: \.self) { value in
                        Button { minutes = value } label: {
                            Text("\(value)").bold().frame(maxWidth: .infinity, minHeight: 46)
                                .foregroundStyle(minutes == value ? .black : .white)
                                .background(minutes == value ? accent : .white.opacity(0.09), in: Capsule())
                        }.accessibilityLabel("\(value) минут")
                    }
                }
                Spacer(minLength: 0)
                VStack(spacing: 12) {
                    Button { start(direct: true) } label: {
                        Label("Открыть Direct", systemImage: "paperplane.fill")
                            .frame(maxWidth: .infinity, minHeight: 56).foregroundStyle(.black)
                            .background(accent, in: RoundedRectangle(cornerRadius: 18))
                    }
                    if !feed {
                        Button { start(direct: false) } label: {
                            Label(mode == .show ? "Лента" : "Лента подписок", systemImage: "rectangle.stack")
                                .frame(maxWidth: .infinity, minHeight: 54).foregroundStyle(.white)
                                .background(.white.opacity(0.09), in: RoundedRectangle(cornerRadius: 18))
                        }
                    }
                }.font(.headline)
                let hidden = [(feed, "Лента"), (reels, "Reels"), (explore, "Explore")].filter { $0.0 }.map { $0.1 }
                Label(hidden.isEmpty ? "Все разделы доступны" : "Скрыто · " + hidden.joined(separator: ", "),
                      systemImage: hidden.isEmpty ? "eye" : "eye.slash").font(.footnote).foregroundStyle(.secondary)
            }.padding(24)
        }
        .onChange(of: phase) { _, value in
            if value == .active { recommendations = mode }
        }
        .sheet(isPresented: $settings) {
            NavigationStack {
                Form {
                    Section {
                        Toggle("Автовоспроизведение видео", isOn: $autoplay)
                        Toggle("Скрывать рекламу", isOn: $hideAds)
                        Picker("Рекомендации", selection: selection) {
                            ForEach(Recommendations.allCases, id: \.self) { item in
                                Text(item.rawValue).tag(item)
                            }
                        }.pickerStyle(.menu)
                    } header: {
                        Text("Лента и видео")
                    } footer: {
                        VStack(alignment: .leading, spacing: 6) {
                            if mode != .show {
                                Text("Откроется лента «Подписки». Истории могут быть недоступны.")
                            }
                            if mode == .pause {
                                Text("Обычная лента вернётся \(deadline.formatted(.dateTime.day().month().hour().minute().locale(Locale(identifier: "ru_RU")))).")
                            }
                            Text("Фильтры действуют только в FocusGram. Реклама определяется по меткам в ленте.")
                        }
                    }
                    Section("Скрыть разделы") {
                        Toggle("Лента", isOn: $feed)
                        Toggle("Reels", isOn: $reels)
                        Toggle("Explore", isOn: $explore)
                    }
                    Toggle("Чёрно-белый режим", isOn: $mono)
                    Section {
                        Text("Таймер идёт и в фоне. Когда время истечёт, окно Instagram закроется. Несохранённые черновики могут пропасть.")
                        Text("Вход проходит на сайте Instagram. Сеанс входа сохраняется в WebKit на этом устройстве.")
                    }.foregroundStyle(.secondary)
                }.navigationTitle("Настройки").toolbar { Button("Готово") { settings = false } }
            }
        }
        .fullScreenCover(item: $session) { active in
            Browser(session: active) { expired in
                session = nil
                finished = expired
            }
        }
        .alert("Время вышло", isPresented: $finished) { Button("Готово") {} }
    }
}
