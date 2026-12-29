import PhotosUI
import UniformTypeIdentifiers
import WebKit

/// WebKit keeps its normal file controls everywhere except the post composer.
@MainActor
final class PostPicker: NSObject, WKScriptMessageHandler, WKUIDelegate, PHPickerViewControllerDelegate,
                        UIDocumentPickerDelegate, UIImagePickerControllerDelegate, UINavigationControllerDelegate,
                        UIAdaptivePresentationControllerDelegate {
    private weak var web: WKWebView?
    private weak var panel: UIViewController?
    private var completion: (([URL]?) -> Void)?
    private var page: URL?
    private var arming: Task<Void, Never>?
    private var preparing: Task<Void, Never>?
    private var working: URL?
    private var staged = [URL]()
    var feedback: ((String) -> Void)?

    static func composer(_ url: URL?) -> Bool {
        guard let url, url.scheme == "https", ["www.instagram.com","instagram.com"].contains(url.host),
              url.user == nil, url.password == nil, url.port == nil else { return false }
        return url.path == "/" || url.pathComponents.dropFirst().first == "create"
    }

    func attach(to web: WKWebView) {
        self.web = web
        web.configuration.userContentController.add(self, contentWorld: .page, name: "postPicker")
    }

    func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
        guard let web, web === message.webView, message.frameInfo.isMainFrame,
              message.body as? String == "post", Self.composer(web.url),
              message.frameInfo.securityOrigin.host == web.url?.host, completion == nil else { return }
        if #available(iOS 18.4, *) {
            // The input's click follows this message on the same WebKit connection.
            // A cancelled click must not hijack a later avatar, DM or file picker.
            web.uiDelegate = self
            arming?.cancel()
            arming = Task { [weak web] in
                do { try await Task.sleep(for: .seconds(1)) } catch { return }
                web?.uiDelegate = nil
            }
        } else {
            // Earlier iOS versions present the multi-file picker themselves.
            Task { _ = await PhotoAccess.request() }
        }
    }

    @available(iOS 18.4, *)
    func webView(_ webView: WKWebView, runOpenPanelWith parameters: WKOpenPanelParameters,
                 initiatedByFrame frame: WKFrameInfo, completionHandler: @escaping ([URL]?) -> Void) {
        arming?.cancel()
        webView.uiDelegate = nil
        guard webView === web, frame.isMainFrame, Self.composer(webView.url),
              frame.securityOrigin.host == webView.url?.host, parameters.allowsMultipleSelection,
              !parameters.allowsDirectories, completion == nil else { return completionHandler(nil) }
        completion = completionHandler
        page = webView.url
        let menu = UIAlertController(title: "Новый пост", message: "Можно выбрать несколько фото и видео в нужном порядке.", preferredStyle: .actionSheet)
        menu.addAction(UIAlertAction(title: "Фото и видео", style: .default) { [weak self] _ in
            self?.panel = nil
            Task { await self?.choosePhotos() }
        })
        menu.addAction(UIAlertAction(title: "Выбрать файлы", style: .default) { [weak self] _ in
            self?.panel = nil
            let files = UIDocumentPickerViewController(forOpeningContentTypes: [.image, .movie], asCopy: true)
            files.allowsMultipleSelection = true
            files.delegate = self
            self?.present(files)
        })
        if UIImagePickerController.isSourceTypeAvailable(.camera) {
            menu.addAction(UIAlertAction(title: "Снять фото или видео", style: .default) { [weak self] _ in
                self?.panel = nil
                let camera = UIImagePickerController()
                camera.sourceType = .camera
                camera.mediaTypes = [UTType.image.identifier, UTType.movie.identifier]
                camera.delegate = self
                self?.present(camera)
            })
        }
        menu.addAction(UIAlertAction(title: "Отмена", style: .cancel) { [weak self] _ in self?.finish(nil) })
        present(menu)
    }

    private func present(_ next: UIViewController) {
        guard completion != nil, let web, web.url == page,
              var host = web.window?.rootViewController else { finish(nil); return }
        while let top = host.presentedViewController {
            if top.isBeingDismissed, let coordinator = top.transitionCoordinator {
                coordinator.animate(alongsideTransition: nil) { [weak self] _ in self?.present(next) }
                return
            }
            host = top
        }
        if let popover = next.popoverPresentationController {
            popover.sourceView = web
            popover.sourceRect = CGRect(x: web.bounds.midX, y: web.bounds.midY, width: 1, height: 1)
        }
        panel = next
        host.present(next, animated: true)
        next.presentationController?.delegate = self
    }

    private func choosePhotos() async {
        let status = await PhotoAccess.request()
        var config = status == .authorized ? PHPickerConfiguration(photoLibrary: .shared()) : PHPickerConfiguration()
        config.filter = .any(of: [.images, .videos])
        config.selection = .ordered
        config.selectionLimit = 0
        config.preferredAssetRepresentationMode = .compatible
        let picker = PHPickerViewController(configuration: config)
        picker.delegate = self
        present(picker)
    }

    private func directory() throws -> URL {
        let path = FileManager.default.temporaryDirectory.appendingPathComponent("Post-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: path, withIntermediateDirectories: false,
                                                attributes: [.protectionKey: FileProtectionType.complete])
        working = path
        return path
    }

    func picker(_ picker: PHPickerViewController, didFinishPicking results: [PHPickerResult]) {
        guard !results.isEmpty, completion != nil else { finish(nil); return }
        picker.isModalInPresentation = true
        let progress = UIAlertController(title: "Подготовка файлов", message: nil, preferredStyle: .alert)
        progress.addAction(UIAlertAction(title: "Отмена", style: .cancel) { [weak self] _ in self?.finish(nil) })
        picker.present(progress, animated: true)
        preparing = Task {
            do {
                let folder = try directory()
                var files = [URL]()
                for (index, item) in results.enumerated() {
                    try Task.checkCancellation()
                    progress.message = "\(index + 1) из \(results.count)"
                    let file = try await Self.copy(item.itemProvider, index: index, to: folder)
                    files.append(file)
                }
                try Task.checkCancellation()
                finish(files)
            } catch {
                if !Task.isCancelled { finish(nil); feedback?("Не удалось загрузить выбранные файлы. Проверь доступ к iCloud и повтори выбор.") }
            }
        }
    }

    // The provider owns its temporary URL only for the lifetime of the callback.
    static func copy(_ provider: NSItemProvider, index: Int, to directory: URL) async throws -> URL {
        let type: UTType = provider.hasItemConformingToTypeIdentifier(UTType.movie.identifier) ? .movie : .image
        return try await withCheckedThrowingContinuation { continuation in
            provider.loadFileRepresentation(forTypeIdentifier: type.identifier) { source, error in
                guard let source else {
                    continuation.resume(throwing: error ?? CocoaError(.fileReadUnknown))
                    return
                }
                do {
                    let file = directory.appendingPathComponent("Media-\(index + 1)").appendingPathExtension(source.pathExtension)
                    try FileManager.default.copyItem(at: source, to: file)
                    continuation.resume(returning: file)
                } catch { continuation.resume(throwing: error) }
            }
        }
    }

    func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) {
        do {
            let folder = try directory()
            let copies = try urls.enumerated().map { index, file in
                let copy = folder.appendingPathComponent("\(index + 1)-" + file.lastPathComponent)
                try FileManager.default.copyItem(at: file, to: copy)
                return copy
            }
            finish(copies)
        } catch { finish(nil); feedback?("Не удалось открыть выбранные файлы") }
    }

    func imagePickerController(_ picker: UIImagePickerController, didFinishPickingMediaWithInfo info: [UIImagePickerController.InfoKey: Any]) {
        do {
            let folder = try directory()
            if let movie = info[.mediaURL] as? URL {
                let file = folder.appendingPathComponent(movie.lastPathComponent)
                try FileManager.default.copyItem(at: movie, to: file)
                finish([file])
            } else if let data = (info[.originalImage] as? UIImage)?.jpegData(compressionQuality: 0.95) {
                let file = folder.appendingPathComponent("Camera.jpg")
                try data.write(to: file)
                finish([file])
            } else { finish(nil) }
        } catch { finish(nil); feedback?("Не удалось подготовить снимок или видео") }
    }

    func imagePickerControllerDidCancel(_ picker: UIImagePickerController) { finish(nil) }
    func documentPickerWasCancelled(_ controller: UIDocumentPickerViewController) { finish(nil) }
    func presentationControllerDidDismiss(_ presentationController: UIPresentationController) {
        if presentationController.presentedViewController === panel { finish(nil) }
    }

    private func finish(_ files: [URL]?) {
        guard let callback = completion else { return }
        completion = nil
        preparing?.cancel()
        preparing = nil
        let valid = web?.url == page && files?.isEmpty == false
        if let working {
            if valid { staged.append(working) } else { try? FileManager.default.removeItem(at: working) }
        }
        working = nil
        let original = page
        page = nil
        let deliver = { [weak web] in callback(valid && web?.url == original ? files : nil) }
        if let parent = panel?.presentingViewController, panel?.isBeingDismissed == false {
            parent.dismiss(animated: true, completion: deliver)
        } else { deliver() }
        panel = nil
    }

    func stop() {
        arming?.cancel()
        web?.uiDelegate = nil
        web?.configuration.userContentController.removeScriptMessageHandler(forName: "postPicker", contentWorld: .page)
        finish(nil)
        for directory in staged { try? FileManager.default.removeItem(at: directory) }
        staged.removeAll()
    }
}
