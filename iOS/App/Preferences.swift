import SwiftUI
import LocalAuthentication
import UserNotifications

enum StartPage: String, Codable, CaseIterable {
    case direct = "Direct", feed = "Лента", following = "Подписки", favorites = "Избранное"
}

struct GrayPeriod: Codable, Identifiable {
    var id = UUID()
    var enabled = true
    var from = 12 * 60
    var until = 14 * 60
}

struct Options: Codable {
    var periods: [GrayPeriod] = []
    var liveTimer = false, dmAlerts = false, bioFonts = false, rotation = false
    var reelSession = 0
    var trackLists = false, dmPreview = false
    var minimal = false, stories = false, direct = false, shop = false, notes = false
    var likes = false, followers = false, blurFeed = false, blurExplore = false, blurReels = false
    var hold = false, singleReel = false, documents = false, storySearch = false
    var scheduled = false, from = 22 * 60, until = 7 * 60
    var cleanLinks = false, hideRead = false, hideTyping = false, hideSeen = false
    var daily = 0, cooldown = 0, breathing = 0, words = 0, reelLimit = 0
    var directDrafts = true
    var saveMedia = false
    var history = false, reminders = false, notifyEnd = false
    var start = StartPage.direct

    var hideDirect: Bool { direct && !minimal }
}

final class Preferences: ObservableObject {
    private let defaults: UserDefaults
    @Published var value: Options {
        didSet { defaults.set(try? JSONEncoder().encode(value), forKey: "focusOptions") }
    }

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        var options = Options()
        // Merge with defaults so new fields don't erase older preferences.
        if let data = defaults.data(forKey: "focusOptions"),
           let stored = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
           let base = try? JSONSerialization.jsonObject(with: JSONEncoder().encode(options)) as? [String: Any],
           let merged = try? JSONSerialization.data(withJSONObject: base.merging(stored) { _, saved in saved }),
           let decoded = try? JSONDecoder().decode(Options.self, from: merged) {
            options = decoded
        }
        value = options
    }
}

@MainActor
final class Access: ObservableObject {
    @Published private(set) var unlocked = false
    @Published private(set) var busy = false
    @Published var failure = false
    @Published private(set) var required = UserDefaults.standard.bool(forKey: "appLock")
    private var context: LAContext?

    func lock() {
        context?.invalidate()
        context = nil
        unlocked = false
        busy = false
    }

    func acceptPIN(_ value: String) -> Bool {
        guard !busy, required, LocalPIN.app.verify(value) else { return false }
        unlocked = true
        return true
    }

    func authenticate(enable: Bool? = nil) {
        guard !busy else { return }
        busy = true
        let request = LAContext()
        context = request
        Task {
            defer { if context === request { busy = false; context = nil } }
            do {
                guard try await request.evaluatePolicy(.deviceOwnerAuthentication,
                    localizedReason: "Подтвердите доступ к FocusGram"), context === request else { return }
                if let enable {
                    UserDefaults.standard.set(enable, forKey: "appLock")
                    if enable { InboxRefresh.clearNotification() }
                    required = enable
                }
                unlocked = true
            } catch {
                if context === request && (error as? LAError)?.code != .userCancel { failure = true }
            }
        }
    }
}

struct LockScreen: View {
    @ObservedObject var access: Access
    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            VStack(spacing: 24) {
                Image(systemName: "lock.fill").font(.largeTitle).foregroundStyle(accent)
                Text("FocusGram").font(.title.bold())
                PINEntry(scope: .app, unlock: access.acceptPIN)
                Button("Разблокировать") { access.authenticate() }
                    .buttonStyle(.borderedProminent).foregroundStyle(.black).disabled(access.busy)
                if access.failure { Text("Проверь код-пароль в настройках iPhone.").font(.footnote) }
            }
        }
    }
}

enum Reminders {
    private static let endID = "focusgram.session.end"

    // Notification services can stall on a fresh install. Keep requests ordered
    // without delaying dismissal of the browser or a subsequent session.
    private static let queue = DispatchQueue(label: "io.vlntnbb.focusgram.reminders")

    static func cancel() {
        queue.async {
            UNUserNotificationCenter.current().removePendingNotificationRequests(withIdentifiers: [endID])
        }
    }

    static func schedule(until end: Date) {
        queue.async {
            let center = UNUserNotificationCenter.current()
            let seconds = end.timeIntervalSinceNow
            guard seconds > 1 else { return }
            let content = UNMutableNotificationContent()
            content.title = "FocusGram"
            content.body = "Время сеанса вышло"
            content.sound = .default
            let trigger = UNTimeIntervalNotificationTrigger(timeInterval: seconds, repeats: false)
            center.add(UNNotificationRequest(identifier: endID, content: content, trigger: trigger))
        }
    }
}
