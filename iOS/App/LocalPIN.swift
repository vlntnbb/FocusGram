import SwiftUI
import Security
import LocalAuthentication

struct LocalPIN: Equatable {
    static let app = Self(account: "app")
    static let direct = Self(account: "direct")
    let account: String
    private var query: [String: Any] {
        [kSecClass as String: kSecClassGenericPassword,
         kSecAttrService as String: "io.vlntnbb.focusgram.local-pin",
         kSecAttrAccount as String: account]
    }

    var exists: Bool { SecItemCopyMatching(query as CFDictionary, nil) == errSecSuccess }
    var title: String { self == .app ? "PIN приложения" : "PIN Direct" }

    func replace(with value: String?) -> Bool {
        guard let value else {
            let code = SecItemDelete(query as CFDictionary)
            return code == errSecSuccess || code == errSecItemNotFound
        }
        guard value.range(of: "^[0-9]{6}$", options: .regularExpression) != nil else { return false }
        let fields: [String: Any] = [kSecValueData as String: Data(value.utf8),
                                      kSecAttrAccessible as String: kSecAttrAccessibleWhenUnlockedThisDeviceOnly]
        let code = SecItemUpdate(query as CFDictionary, fields as CFDictionary)
        if code == errSecItemNotFound {
            return SecItemAdd(query.merging(fields) { _, rhs in rhs } as CFDictionary, nil) == errSecSuccess
        }
        return code == errSecSuccess
    }

    func verify(_ pin: String) -> Bool {
        let attemptsKey = "failedAttempts." + account
        let dateKey = "retryAt." + account
        let defaults = UserDefaults.standard
        guard defaults.double(forKey: dateKey) <= Date().timeIntervalSince1970 else { return false }
        var result: CFTypeRef?
        var params = query
        params[kSecReturnData as String] = true
        guard SecItemCopyMatching(params as CFDictionary, &result) == errSecSuccess, let saved = result as? Data else { return false }
        if saved == Data(pin.utf8) {
            defaults.removeObject(forKey: attemptsKey)
            defaults.removeObject(forKey: dateKey)
            return true
        }
        let attempts = defaults.integer(forKey: attemptsKey) + 1
        defaults.set(attempts, forKey: attemptsKey)
        if attempts >= 5 {
            defaults.set(Date().addingTimeInterval(60).timeIntervalSince1970, forKey: dateKey)
            defaults.set(0, forKey: attemptsKey)
        }
        return false
    }
}

struct PINSettings: View {
    let scope: LocalPIN
    @Environment(\.dismiss) private var dismiss
    @State private var first = ""
    @State private var second = ""
    @State private var error = false
    @State private var saving = false

    private func save(_ value: String?) {
        saving = true
        Task {
            defer { saving = false }
            let ok = try? await LAContext().evaluatePolicy(.deviceOwnerAuthentication, localizedReason: "Подтвердите изменение PIN в FocusGram")
            guard ok == true, scope.replace(with: value) else { error = true; return }
            dismiss()
        }
    }

    var body: some View {
        Form {
            Section {
                SecureField("6 цифр", text: $first)
                SecureField("Повтори PIN", text: $second)
                Button("Сохранить") { save(first) }.disabled(first.count != 6 || first != second || saving)
            } footer: {
                Text("Сначала включи блокировку. PIN даёт дополнительный способ входа наряду с системной проверкой. Менять его может владелец iPhone.")
            }.keyboardType(.numberPad)
            if scope.exists {
                Button("Удалить PIN", role: .destructive) { save(nil) }.disabled(saving)
            }
        }.navigationTitle(scope.title)
            .alert("Не удалось изменить PIN", isPresented: $error) { Button("Готово") {} }
    }
}

struct PINEntry: View {
    let scope: LocalPIN
    let unlock: (String) -> Bool
    @State private var pin = ""
    @State private var failed = false

    var body: some View {
        if scope.exists {
            SecureField(scope.title, text: $pin).multilineTextAlignment(.center)
                .textFieldStyle(.roundedBorder).keyboardType(.numberPad).frame(maxWidth: 200)
                .onChange(of: pin) { _, value in
                    if value.count >= 6 {
                        failed = !unlock(value)
                        pin = ""
                    }
                }
            if failed { Text("Проверь PIN. После 5 ошибок нужна пауза в минуту.").font(.caption) }
        }
    }
}
