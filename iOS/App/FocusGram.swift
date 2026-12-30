import SwiftUI

final class OrientationDelegate: NSObject, UIApplicationDelegate {
    func application(_ application: UIApplication, supportedInterfaceOrientationsFor window: UIWindow?) -> UIInterfaceOrientationMask {
        Preferences().value.rotation ? .allButUpsideDown : .portrait
    }
}

@main
struct FocusGram: App {
    @UIApplicationDelegateAdaptor(OrientationDelegate.self) private var orientation
    @StateObject private var access = Access()
    @Environment(\.scenePhase) private var phase

    var body: some Scene {
        WindowGroup {
            Group {
                if access.required && !access.unlocked { LockScreen(access: access) }
                else { Home() }
            }.environmentObject(access).tint(accent).preferredColorScheme(.dark)
        }
        .backgroundTask(.appRefresh(InboxRefresh.id)) { await InboxRefresh.check() }
        .onChange(of: phase) { _, value in
            if value == .background {
                if access.required { access.lock() }
                let options = Preferences().value
                if options.dmAlerts && !options.hideDirect { InboxRefresh.schedule(enabled: true) }
            }
        }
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
    @StateObject private var preferences = Preferences()
    @StateObject private var activity = Activity()
    @State private var message: String?
    @State private var stats = false
    @State private var gate = false
    @State private var pending: String?
    @State private var approved = false
    @State private var requestedPath: String?
    @AppStorage("showTimerTip") private var showTip = true
    @Environment(\.verticalSizeClass) private var vertical
    private var compact: Bool { vertical == .compact }

    private var options: Options { preferences.value }
    private var hideFeed: Bool { feed || options.minimal }
    private var reelBlocked: Bool {
        reels || options.minimal || (options.reelLimit > 0 && activity.usage(.now).reels >= Double(options.reelLimit * 60))
    }
    private var rules: Rules {
        Rules(feed: hideFeed, reels: reelBlocked, explore: explore || options.minimal, mono: mono,
              autoplay: autoplay, hideAds: hideAds, recommendations: mode == .show, options: options)
    }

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

    private func launchRequestedPage() {
        if let path = requestedPath { requestedPath = nil; start(path) }
    }

    private func start(_ path: String, afterGate: Bool = false) {
        let now = Date()
        activity.expireSession(at: now, cooldown: options.cooldown)
        if activity.remaining(at: now, limit: options.daily) <= 0 {
            message = "Дневной лимит исчерпан. Новый отсчёт начнётся в полночь."
            return
        }
        let wait = activity.wait(at: now, options: options)
        if wait > 0 { message = "До следующего сеанса \(Activity.duration(wait))"; return }
        if !afterGate && (options.breathing > 0 || options.words > 0) {
            pending = path
            approved = false
            gate = true
            return
        }
        let end = now.addingTimeInterval(Double(minutes * 60))
        LiveTimer.removeExpired(except: nil)
        activity.start(now, path: path, end: end)
        session = Session(path: path, end: end, rules: rules)
        if options.notifyEnd { Reminders.schedule(until: end) }
    }

    private func launchButton(_ page: StartPage, primary: Bool) -> some View {
        let name = page == .direct ? "Открыть Direct" :
            (page == .following || (page == .feed && mode != .show)) ? "Лента подписок" : page.rawValue
        let path: String
        switch page {
        case .direct: path = "/direct/inbox/"
        case .feed: path = rules.feedPath
        case .following: path = "/?variant=following"
        case .favorites: path = "/?variant=favorites"
        }
        return Button { start(path) } label: {
            Label(name, systemImage: page == .direct ? "paperplane.fill" : page == .favorites ? "star.fill" : "rectangle.stack")
                .frame(maxWidth: .infinity, minHeight: 54).foregroundStyle(primary ? Color.black : Color.white)
                .background(primary ? accent : .white.opacity(0.09), in: RoundedRectangle(cornerRadius: 18))
        }
    }

    private var primary: StartPage {
        if hideFeed { return .direct }
        if options.hideDirect && options.start == .direct { return .feed }
        return options.start
    }

    private var hidden: [String] {
        [(hideFeed, "Лента"), (reelBlocked, "Reels"), (explore || options.minimal, "Explore"),
         (options.hideDirect, "Direct"), (options.stories || options.minimal, "Истории")].filter { $0.0 }.map { $0.1 }
    }

    var body: some View {
        ZStack {
            LinearGradient(colors: [Color(red: 0.06, green: 0.2, blue: 0.18), .black],
                           startPoint: .topLeading, endPoint: .bottomTrailing).ignoresSafeArea()
            VStack(spacing: 14) {
                HStack {
                    Text("FocusGram").font(.title2.bold())
                    Spacer()
                    Button { stats = true } label: {
                        Image(systemName: "chart.bar.fill").padding(13).background(.white.opacity(0.09), in: Circle())
                    }.accessibilityLabel("Статистика")
                    Button { settings = true } label: {
                        Image(systemName: "slider.horizontal.3").padding(13).background(.white.opacity(0.09), in: Circle())
                    }.accessibilityLabel("Настройки")
                }
                Spacer(minLength: 0)
                if !compact { Text("Время на Instagram").font(.headline).foregroundStyle(.secondary) }
                Menu {
                    Picker("Длительность", selection: $minutes) {
                        ForEach(1...30, id: \.self) { Text("\($0) мин").tag($0) }
                    }
                } label: {
                    if compact { Label("\(minutes) мин", systemImage: "chevron.down") }
                    else { durationRing }
                }
                    .accessibilityLabel("Длительность сеанса")
                    .accessibilityValue("\(minutes) мин")
                HStack {
                    ForEach([5, 10, 15, 30], id: \.self) { value in
                        Button { minutes = value } label: {
                            Text("\(value)").bold().frame(maxWidth: .infinity, minHeight: 46)
                                .foregroundStyle(minutes == value ? .black : .white)
                                .background(minutes == value ? accent : .white.opacity(0.09), in: Capsule())
                        }.accessibilityLabel("\(value) минут")
                    }
                }
                if showTip && !compact {
                    Button { showTip = false } label: {
                        Label("Нажми на круг для выбора 1–30 минут", systemImage: "xmark.circle")
                            .font(.caption).foregroundStyle(.white.opacity(0.7))
                    }
                }
                TimelineView(.periodic(from: .now, by: 1)) { context in
                    let wait = activity.wait(at: context.date, options: options)
                    let left = activity.remaining(at: context.date, limit: options.daily)
                    Text(wait > 0 ? "Перерыв · \(Activity.duration(wait))" :
                         left.isFinite ? "Осталось сегодня · \(Activity.duration(left))" :
                         "Сегодня · \(Activity.duration(activity.usage(context.date).seconds))")
                        .font(.subheadline.monospacedDigit()).foregroundStyle(.secondary)
                }
                Spacer(minLength: 0)
                if let resume = activity.resume, session == nil {
                    TimelineView(.periodic(from: .now, by: 1)) { context in
                        if resume.end > context.date {
                            Button("Продолжить сеанс · " + Activity.duration(resume.end.timeIntervalSince(context.date))) {
                                guard resume.end > .now, activity.remaining(at: .now, limit: options.daily) > 0 else {
                                    activity.finish(at: min(.now, resume.end), cooldown: options.cooldown)
                                    return
                                }
                                let path = resume.direct || hideFeed ? rules.fallback : rules.feedPath
                                session = Session(path: path, end: resume.end, rules: rules)
                            }
                        } else {
                            Color.clear.frame(height: 0).onAppear { activity.expireSession(at: .now, cooldown: options.cooldown) }
                        }
                    }
                }
                let stack = compact ? AnyLayout(HStackLayout(spacing: 12)) : AnyLayout(VStackLayout(spacing: 12))
                stack {
                    launchButton(primary, primary: true)
                    if !hideFeed && !options.hideDirect {
                        launchButton(primary == .direct ? .feed : .direct, primary: false)
                    }
                }.font(.headline)
                Label(hidden.isEmpty ? "Все разделы доступны" : "Скрыто · " + hidden.joined(separator: ", "),
                      systemImage: hidden.isEmpty ? "eye" : "eye.slash").font(.footnote).foregroundStyle(.secondary)
            }.padding(.horizontal, 24).padding(.vertical, 16)
                .accessibilityHidden(session != nil)
        }
        .onAppear {
            if session == nil {
                activity.expireSession(at: .now, cooldown: options.cooldown)
                LiveTimer.removeExpired(except: options.liveTimer ? activity.resume?.end : nil)
            }
        }
        .onChange(of: phase) { _, value in
            if value == .active { recommendations = mode }
        }
        .sheet(isPresented: $settings, onDismiss: launchRequestedPage) {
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
                    FocusSettings(options: $preferences.value, feed: $feed, reels: $reels,
                                  explore: $explore, mono: $mono, activity: activity) { path in
                        requestedPath = path
                        settings = false
                    }
                    Section {
                        Button("Открыть настройки Instagram") {
                            requestedPath = "/accounts/settings/?entrypoint=profile"
                            settings = false
                        }
                    }
                    Section {
                        Text("Таймер идёт и в фоне. Когда время истечёт, окно Instagram закроется. В разделе «Конфиденциальность» можно настроить сохранение текста в Direct.")
                        Text("Вход проходит на сайте Instagram. Сеанс входа сохраняется в WebKit на этом устройстве.")
                    }.foregroundStyle(.secondary)
                }.navigationTitle("Настройки").toolbar { Button("Готово") { settings = false } }
            }
        }
        .sheet(isPresented: $stats, onDismiss: launchRequestedPage) {
            ActivityView(activity: activity, limit: options.daily, allowReels: !reelBlocked) { path in
                requestedPath = path
                stats = false
            }
        }
        .sheet(isPresented: $gate, onDismiss: {
            if approved, let path = pending { start(path, afterGate: true) }
            pending = nil
        }) {
            StartGate(options: options) { approved = true; gate = false }
        }
        .fullScreenCover(item: $session) { active in
            Browser(session: active, activity: activity) { reason in
                session = nil
                message = reason
            }
        }
        .alert(message ?? "", isPresented: Binding(get: { message != nil }, set: { if !$0 { message = nil } })) {
            Button("Готово") {}
        }
    }

    private var durationRing: some View {
        ZStack {
            Circle().stroke(.white.opacity(0.09), lineWidth: 9)
            Circle().trim(from: 0, to: CGFloat(minutes) / 30)
                .stroke(accent, style: StrokeStyle(lineWidth: 9, lineCap: .round))
                .rotationEffect(.degrees(-90)).animation(.easeOut, value: minutes)
            VStack {
                Text("\(minutes)").font(.system(size: 66, weight: .medium, design: .rounded))
                Label("мин", systemImage: "chevron.down").foregroundStyle(accent)
            }
        }.frame(maxWidth: 220, maxHeight: 220).aspectRatio(1, contentMode: .fit).padding(6)
        .foregroundStyle(.white)
    }
}
