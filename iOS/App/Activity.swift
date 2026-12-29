import SwiftUI

struct DayUsage: Codable {
    var seconds: TimeInterval = 0
    var reels: TimeInterval = 0
    var starts = 0
    var count = 0
}

struct ReelVisit: Identifiable, Codable {
    let path: String
    let time: Date
    var id: String { path }

    static func path(for url: URL?) -> String? {
        guard let url, ["www.instagram.com", "instagram.com"].contains(url.host) else { return nil }
        let parts = url.pathComponents
        guard parts.count == 3, ["reels", "reel"].contains(parts[1]),
              parts[2].range(of: #"^[a-zA-Z0-9_-]{1,64}$"#, options: .regularExpression) != nil else { return nil }
        return "/reel/\(parts[2])/"
    }
}

final class Activity: ObservableObject {
    private let defaults: UserDefaults
    private let calendar: Calendar
    @Published private(set) var days: [String: DayUsage]
    @Published private(set) var history: [ReelVisit]
    @Published private var nextStart: Date
    private var lastSave = Date.distantPast
    private var currentReel: String?

    init(defaults: UserDefaults = .standard, calendar: Calendar = .autoupdatingCurrent) {
        self.defaults = defaults
        self.calendar = calendar
        days = (try? JSONDecoder().decode([String: DayUsage].self, from: defaults.data(forKey: "days") ?? Data())) ?? [:]
        history = (try? JSONDecoder().decode([ReelVisit].self, from: defaults.data(forKey: "reelVisits") ?? Data())) ?? []
        nextStart = defaults.object(forKey: "nextStart") as? Date ?? .distantPast
    }

    private func key(_ date: Date) -> String {
        let c = calendar.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", c.year!, c.month!, c.day!)
    }

    func usage(_ date: Date) -> DayUsage { days[key(date)] ?? DayUsage() }

    func remaining(at date: Date, limit: Int) -> TimeInterval {
        limit > 0 ? max(0, Double(limit * 60) - usage(date).seconds) : .infinity
    }

    func wait(at date: Date, options: Options) -> TimeInterval {
        options.cooldown > 0 ? max(0, nextStart.timeIntervalSince(date)) : 0
    }

    func start(_ date: Date) {
        currentReel = nil
        days[key(date), default: DayUsage()].starts += 1
        save(date)
    }

    func finish(at date: Date, cooldown: Int) {
        nextStart = date.addingTimeInterval(Double(cooldown * 60))
        defaults.set(nextStart, forKey: "nextStart")
        save(date)
    }

    func record(from start: Date, to end: Date, url: URL?, keepHistory: Bool) {
        guard start < end else { return }
        let reel = ReelVisit.path(for: url)
        let viewing = reel != nil || (url?.path == "/reels" && ["www.instagram.com", "instagram.com"].contains(url?.host))
        if let reel, reel != currentReel {
            days[key(start), default: DayUsage()].count += 1
            if keepHistory {
                history = [ReelVisit(path: reel, time: start)] + history.filter { $0.path != reel }.prefix(99)
                defaults.set(try? JSONEncoder().encode(history), forKey: "reelVisits")
            }
        }
        currentReel = reel
        var cursor = start
        while cursor < end, let midnight = calendar.dateInterval(of: .day, for: cursor)?.end {
            let stop = min(end, midnight)
            let elapsed = stop.timeIntervalSince(cursor)
            days[key(cursor), default: DayUsage()].seconds += elapsed
            if viewing { days[key(cursor), default: DayUsage()].reels += elapsed }
            cursor = stop
        }
        if end.timeIntervalSince(lastSave) >= 5 { save(end) }
    }

    func clearHistory() {
        history = []
        defaults.removeObject(forKey: "reelVisits")
    }

    func save(_ now: Date) {
        let oldest = key(calendar.date(byAdding: .day, value: -29, to: now)!)
        days = days.filter { $0.key >= oldest }
        defaults.set(try? JSONEncoder().encode(days), forKey: "days")
        lastSave = now
    }

    static func duration(_ time: TimeInterval) -> String {
        let seconds = max(0, Int(time.rounded(.up)))
        if seconds < 60 { return "\(seconds) с" }
        if seconds < 3600 { return "\(seconds / 60) мин \(seconds % 60) с" }
        return "\(seconds / 3600) ч \(seconds / 60 % 60) мин"
    }
}

struct ActivityView: View {
    @ObservedObject var activity: Activity
    let limit: Int
    let allowReels: Bool
    let open: (String) -> Void
    @State private var range = 7
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        let today = activity.usage(Date())
        let dates = (0..<range).compactMap { Calendar.current.date(byAdding: .day, value: -$0, to: .now) }
        let peak = max(1, dates.map { activity.usage($0).seconds }.max() ?? 1)
        NavigationStack {
            List {
                Section("Сегодня") {
                    LabeledContent("В Instagram", value: Activity.duration(today.seconds))
                    if limit > 0 { LabeledContent("Осталось", value: Activity.duration(activity.remaining(at: .now, limit: limit))) }
                    LabeledContent("Сеансы", value: "\(today.starts)")
                    LabeledContent("Reels · \(today.count)", value: Activity.duration(today.reels))
                }
                if !activity.history.isEmpty {
                    Section {
                        NavigationLink("История Reels") {
                            List {
                                ForEach(activity.history) { visit in
                                    Button { open(visit.path) } label: {
                                        VStack(alignment: .leading) {
                                            Text(visit.path)
                                            Text(visit.time.formatted()).font(.footnote).foregroundStyle(.secondary)
                                        }
                                    }.disabled(!allowReels)
                                }
                                Button("Очистить историю", role: .destructive) { activity.clearHistory() }
                            }.navigationTitle("История Reels")
                        }
                    } footer: {
                        if !allowReels { Text("Для повторного просмотра включи Reels в настройках.") }
                    }
                }
                Section {
                    Picker("Период", selection: $range) {
                        Text("7 дней").tag(7)
                        Text("30 дней").tag(30)
                    }.pickerStyle(.segmented)
                    ForEach(dates, id: \.self) { date in
                        let day = activity.usage(date)
                        VStack(spacing: 8) {
                            HStack {
                                Text(date.formatted(.dateTime.day().month().locale(Locale(identifier: "ru_RU"))))
                                Spacer()
                                Text(Activity.duration(day.seconds)).monospacedDigit()
                            }
                            ProgressView(value: day.seconds, total: peak)
                            if day.starts > 0 || day.reels > 0 {
                                Text("Сеансы · \(day.starts)     Reels · \(Activity.duration(day.reels))")
                                    .font(.caption).foregroundStyle(.secondary).frame(maxWidth: .infinity, alignment: .leading)
                            }
                        }.padding(.vertical, 3)
                    }
                } footer: {
                    Text("Учитывается время активного окна Instagram в FocusGram. Данные за 30 дней хранятся на iPhone. Счётчик Reels учитывает переходы по адресам роликов.")
                }
            }.navigationTitle("Статистика").toolbar { Button("Готово") { dismiss() } }
        }
    }
}
