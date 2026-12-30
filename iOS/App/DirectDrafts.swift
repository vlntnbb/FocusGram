import CryptoKit
import SwiftUI
import WebKit

/// All sessions share this queue. A last edit, a reopen and a manual purge must stay in order.
final class DraftFiles: Sendable {
    static let shared = DraftFiles(directory: URL.applicationSupportDirectory.appending(path: "DirectDrafts", directoryHint: .isDirectory))
    private let queue = DispatchQueue(label: "io.vlntnbb.focusgram.drafts", qos: .userInitiated)
    private let directory: URL

    init(directory: URL) { self.directory = directory }

    private func remove(_ url: URL) throws {
        do { try FileManager.default.removeItem(at: url) }
        catch CocoaError.fileNoSuchFile { }
    }

    private func access(_ key: String, edit: String?) throws -> String {
        let name = SHA256.hash(data: Data(key.utf8)).map { String(format: "%02x", $0) }.joined()
        let file = directory.appending(path: name)
        guard let edit else {
            do { return try String(contentsOf: file, encoding: .utf8) }
            catch CocoaError.fileReadNoSuchFile { return "" }
        }
        if edit.isEmpty {
            try remove(file)
        } else {
            if !FileManager.default.fileExists(atPath: directory.path) {
                try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true,
                    attributes: [.protectionKey: FileProtectionType.complete])
            }
            var folder = directory
            var values = URLResourceValues()
            values.isExcludedFromBackup = true
            try folder.setResourceValues(values)
            try Data(edit.utf8).write(to: file, options: [.atomic, .completeFileProtection])
        }
        return ""
    }

    func update(_ key: String, edit: String?, completion: @escaping @MainActor (Result<String, Error>) -> Void) {
        queue.async {
            let result = Result { try self.access(key, edit: edit) }
            DispatchQueue.main.async { completion(result) }
        }
    }

    func eraseAll() async throws {
        try await withCheckedThrowingContinuation { (reply: CheckedContinuation<Void, Error>) in
            queue.async { reply.resume(with: Result { try self.remove(self.directory) }) }
        }
    }
}

@MainActor
final class DirectDrafts: NSObject, WKScriptMessageHandlerWithReply {
    private let files: DraftFiles
    weak var chats: ChatAccess?
    weak var access: Access?
    var active = false
    var failure: (() -> Void)?

    init(files: DraftFiles = .shared) { self.files = files }

    func attach(to web: WKWebView) {
        web.configuration.userContentController.addScriptMessageHandler(self, contentWorld: .defaultClient, name: "directDraft")
    }

    private func allows(_ thread: String, on web: WKWebView?) -> Bool {
        guard let chats, chats.current == thread, !chats.covered, let access, !access.required || access.unlocked,
              let url = web?.url, url.scheme == "https", ["www.instagram.com","instagram.com"].contains(url.host),
              url.user == nil, url.password == nil, url.port == nil,
              let path = URLComponents(url: url, resolvingAgainstBaseURL: false)?.percentEncodedPath else { return false }
        let route = path.hasSuffix("/") ? String(path.dropLast()) : path
        return route == "/direct/t/" + thread || route == "/direct/inbox" || route == "/direct"
    }

    func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage,
                               replyHandler: @escaping @MainActor (Any?, String?) -> Void) {
        let origin = message.frameInfo.securityOrigin
        guard message.frameInfo.isMainFrame, origin.protocol == "https", origin.host == message.webView?.url?.host,
              let data = message.body as? [String:String], let thread = data["thread"], thread != "inbox",
              thread.range(of: #"^[a-zA-Z0-9_-]{1,80}$"#, options: .regularExpression) != nil,
              let account = data["account"], account.range(of: #"^[a-zA-Z0-9._]{0,30}$"#, options: .regularExpression) != nil,
              allows(thread, on: message.webView) else { replyHandler(NSNull(), nil); return }
        let edit = data["edit"]
        guard edit != nil || active else { replyHandler(NSNull(), nil); return }
        files.update(account + "/" + thread, edit: edit) { [weak self, weak web = message.webView] result in
            switch result {
            case .success(let value):
                guard let self, self.active, self.allows(thread, on: web) else { replyHandler(NSNull(), nil); return }
                replyHandler(value, nil)
            case .failure:
                self?.failure?()
                replyHandler(NSNull(), nil)
            }
        }
    }
}

struct DraftSettings: View {
    @Binding var enabled: Bool
    @State private var confirm = false
    @State private var failed = false
    @State private var deleting = false

    var body: some View {
        Section {
            Toggle("Черновики в Direct", isOn: Binding(get: { enabled }, set: { value in
                if value { enabled = true } else { confirm = true }
            })).disabled(deleting)
        } footer: {
            Text("Текст сохраняется на этом iPhone при наборе. Открой тот же чат и коснись пустого поля, чтобы продолжить. После отправки или очистки поля черновик удалится. Вложения и ссылка на исходное сообщение не сохраняются.")
        }
        .confirmationDialog("Выключить сохранение и удалить все черновики Direct с этого iPhone?",
                            isPresented: $confirm, titleVisibility: .visible) {
            Button("Выключить и удалить", role: .destructive) {
                deleting = true
                Task {
                    defer { deleting = false }
                    do { try await DraftFiles.shared.eraseAll(); enabled = false }
                    catch { failed = true }
                }
            }
            Button("Отмена", role: .cancel) {}
        }
        .alert("Не удалось удалить черновики", isPresented: $failed) { Button("Готово") {} }
    }
}
