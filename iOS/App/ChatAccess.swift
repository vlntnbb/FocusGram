import SwiftUI
import LocalAuthentication

@MainActor
final class ChatAccess: ObservableObject {
    private let store: UserDefaults
    @Published private(set) var all: Bool
    @Published private(set) var conversations: Set<String>
    @Published private(set) var current: String?
    @Published private(set) var granted: String?
    @Published private(set) var busy = false
    @Published var failure = false
    private var request: LAContext?

    init(store: UserDefaults = .standard) {
        self.store = store
        all = store.bool(forKey: "lockInbox")
        conversations = Set(store.stringArray(forKey: "lockedThreads") ?? [])
    }

    static func route(_ url: URL?) -> String? {
        guard let url, ["www.instagram.com", "instagram.com"].contains(url.host),
              url.pathComponents.dropFirst().first == "direct" else { return nil }
        let parts = url.pathComponents
        if parts.count >= 4 && parts[2] == "t" { return parts[3] }
        return "inbox"
    }

    var protected: Bool {
        guard let current else { return false }
        return all || conversations.contains(current)
    }

    var covered: Bool { protected && granted != current }

    func visit(_ url: URL?) {
        let next = Self.route(url)
        guard next != current else { return }
        let allow = all && current != nil && next != nil && granted == current
        reset()
        current = next
        if allow { granted = next }
    }

    func reset() {
        request?.invalidate()
        request = nil
        busy = false
        granted = nil
        failure = false
    }

    func authenticate(_ success: @escaping () -> Void) {
        guard !busy else { return }
        busy = true
        failure = false
        let context = LAContext()
        request = context
        Task {
            defer { if request === context { busy = false; request = nil } }
            do {
                guard try await context.evaluatePolicy(.deviceOwnerAuthentication,
                    localizedReason: "Подтвердите доступ к Direct"), request === context else { return }
                success()
            } catch {
                if request === context { failure = true }
            }
        }
    }

    func acceptPIN(_ value: String) -> Bool {
        guard !busy, covered, LocalPIN.direct.verify(value) else { return false }
        granted = current
        return true
    }

    func unlock() {
        authenticate { self.granted = self.current }
    }

    func toggleInbox() {
        authenticate {
            self.all.toggle()
            if self.all { InboxRefresh.clearNotification() }
            self.store.set(self.all, forKey: "lockInbox")
        }
    }

    func toggleCurrent() {
        guard let key = current, key != "inbox" else { return }
        authenticate {
            if self.conversations.contains(key) { self.conversations.remove(key) }
            else { self.conversations.insert(key); InboxRefresh.clearNotification() }
            self.granted = key
            self.store.set(Array(self.conversations), forKey: "lockedThreads")
        }
    }

    func clear() {
        authenticate {
            self.conversations = []
            self.store.removeObject(forKey: "lockedThreads")
        }
    }
}

struct ChatCover: View {
    @ObservedObject var chats: ChatAccess
    let close: () -> Void

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            VStack(spacing: 20) {
                Image(systemName: "lock.fill").font(.largeTitle).foregroundStyle(accent)
                Text(chats.all ? "Direct заблокирован" : "Чат заблокирован").font(.title2.bold())
                PINEntry(scope: .direct, unlock: chats.acceptPIN).id(chats.current)
                Button("Разблокировать") { chats.unlock() }.disabled(chats.busy)
                    .buttonStyle(.borderedProminent).foregroundStyle(.black)
                Button("Закрыть", action: close)
                if chats.failure { Text("Доступ не подтверждён").foregroundStyle(.secondary) }
            }
        }
    }
}
