import Photos
import SwiftUI

enum PhotoAccess {
    static var status: PHAuthorizationStatus { PHPhotoLibrary.authorizationStatus(for: .readWrite) }

    @MainActor
    static func request() async -> PHAuthorizationStatus {
        if status == .notDetermined { return await PHPhotoLibrary.requestAuthorization(for: .readWrite) }
        return status
    }

    static func description(_ status: PHAuthorizationStatus) -> String {
        switch status {
        case .authorized: "Полный доступ"
        case .limited: "Ограниченный доступ"
        case .denied: "Доступ запрещён"
        case .restricted: "Ограничено на iPhone"
        case .notDetermined: "При создании поста"
        @unknown default: "Проверить доступ"
        }
    }
}

struct PhotoAccessSettings: View {
    @Environment(\.scenePhase) private var phase
    @Environment(\.openURL) private var openURL
    @State private var status = PhotoAccess.status

    var body: some View {
        Section {
            LabeledContent("Фото и видео", value: PhotoAccess.description(status))
            if status == .notDetermined {
                Button("Запросить полный доступ") {
                    Task { status = await PhotoAccess.request() }
                }
            } else if status != .restricted {
                Button("Изменить доступ на iPhone") {
                    if let url = URL(string: UIApplication.openSettingsURLString) { openURL(url) }
                }
            }
        } header: {
            Text("Медиатека")
        } footer: {
            Text("Нажми «+» в ленте и выбери сразу несколько фото и видео. Порядок касаний задаёт порядок в посте. Полный доступ можно разрешить при первом выборе. В Instagram попадут только выбранные файлы.")
        }
        .onChange(of: phase) { _, value in
            if value == .active { status = PhotoAccess.status }
        }
    }
}
