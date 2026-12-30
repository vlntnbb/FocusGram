import SwiftUI
import WebKit

struct ShareView: UIViewControllerRepresentable {
    let url: URL

    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: [url], applicationActivities: nil)
    }

    func updateUIViewController(_ controller: UIActivityViewController, context: Context) {}
}

extension Navigator: WKDownloadDelegate {
    static func trustedFile(_ url: URL) -> Bool {
        guard url.scheme == "https", let host = url.host, url.user == nil, url.password == nil, url.port == nil else { return false }
        return ["instagram.com", "cdninstagram.com", "fbcdn.net"].contains { host == $0 || host.hasSuffix("." + $0) }
    }

    func isAttachment(_ url: URL) -> Bool {
        guard let page = web.url, page.scheme == "https", page.path.hasPrefix("/direct/t/"),
              ChatAccess.route(page) != nil else { return false }
        return Self.trustedFile(url)
    }

    func saveVisibleMedia() {
        guard session.rules.options.saveMedia, let page = currentShareURL,
              ["reel", "reels", "p", "stories"].contains(page.pathComponents.dropFirst().first) else {
            failureMessage = "Открой отдельный пост, ролик или историю"
            return
        }
        let code = page.pathComponents.dropFirst(2).first ?? ""
        let post = (try? JSONEncoder().encode(code)).map { String(decoding: $0, as: UTF8.self) } ?? "\"\""
        let source = """
            (() => {
                const area = node => {
                    const r = node.getBoundingClientRect();
                    return Math.max(0, Math.min(innerWidth, r.right) - Math.max(0, r.left)) *
                        Math.max(0, Math.min(innerHeight, r.bottom) - Math.max(0, r.top));
                };
                const nodes = Array.from(document.querySelectorAll('video,img')).filter(node =>
                    area(node) > 16000 && getComputedStyle(node).visibility === 'visible');
                const best = nodes.sort((a,b) => area(b) - area(a))[0];
                if (!best) return '';
                const src = best.currentSrc || best.src || '';
                if (best.tagName === 'VIDEO' && (!src || src.startsWith('blob:'))) {
                    const code = \(post);
                    return best.querySelector('source[src^="https:"]')?.src ||
                        window.__fgVideo?.(code) || document.querySelector('meta[property="og:video"]')?.content || src;
                }
                return src;
            })()
            """
        web.evaluateJavaScript(source) { [weak self] value, _ in
            guard let self, self.download == nil, self.downloaded == nil, self.currentShareURL == page else { return }
            if let raw = value as? String, let address = URL(string: raw),
               MediaExport.localBlob(address, page: self.web.url) ||
               (Self.trustedFile(address) && address.pathExtension.lowercased() == "m3u8") {
                self.export(address, document: false)
                return
            }
            guard let string = value as? String, let file = URL(string: string), Self.trustedFile(file) else {
                self.failureMessage = "Нет прямой ссылки на файл"
                return
            }
            self.web.startDownload(using: URLRequest(url: file)) { [weak self] transfer in
                guard let self, self.download == nil, self.currentShareURL == page else {
                    transfer.cancel()
                    return
                }
                self.download = transfer
                transfer.delegate = self
            }
        }
    }

    func export(_ address: URL, document: Bool) {
        guard exportTask == nil, downloaded == nil, download == nil else { return }
        let page = web.url
        failureMessage = "Подготовка файла…"
        exportTask = Task {
            defer { exportTask = nil }
            do {
                let file: URL
                if address.scheme == "blob" {
                    file = try await MediaExport.copyBlob(address, from: web, document: document)
                } else {
                    file = try await MediaExport.exportStream(address)
                }
                guard !Task.isCancelled, web.url == page else {
                    try? FileManager.default.removeItem(at: file.deletingLastPathComponent())
                    return
                }
                downloaded = file
                share = file
            } catch {
                failureMessage = "Не удалось сохранить файл. Проверь формат и размер до 100 МБ."
            }
        }
    }

    static func shouldDownload(_ response: URLResponse, canDisplay: Bool) -> Bool {
        guard let reply = response as? HTTPURLResponse, (200...299).contains(reply.statusCode) else { return false }
        let disposition = reply.value(forHTTPHeaderField: "Content-Disposition")?.lowercased()
        return disposition?.hasPrefix("attachment") == true || !canDisplay ||
            ["application/octet-stream", "application/pdf", "application/zip"].contains(reply.mimeType)
    }

    func webView(_ webView: WKWebView, decidePolicyFor response: WKNavigationResponse,
                 decisionHandler: @escaping (WKNavigationResponsePolicy) -> Void) {
        guard response.isForMainFrame, let url = response.response.url, url == attachmentRequest,
              isAttachment(url), Self.shouldDownload(response.response, canDisplay: response.canShowMIMEType) else {
            decisionHandler(.allow)
            return
        }
        attachmentRequest = nil
        decisionHandler(.download)
    }

    func webView(_ webView: WKWebView, navigationResponse: WKNavigationResponse, didBecome download: WKDownload) {
        start(transfer: download)
    }

    func webView(_ webView: WKWebView, navigationAction: WKNavigationAction, didBecome download: WKDownload) {
        start(transfer: download)
    }

    private func start(transfer download: WKDownload) {
        guard self.download == nil && downloaded == nil && exportTask == nil else { download.cancel(); return }
        self.download = download
        download.delegate = self
    }

    func download(_ download: WKDownload, decideDestinationUsing response: URLResponse, suggestedFilename: String,
                  completionHandler: @escaping (URL?) -> Void) {
        let name = (suggestedFilename as NSString).lastPathComponent
        let type = response.mimeType ?? ""
        let media = session.rules.options.saveMedia && (type.hasPrefix("image/") || type.hasPrefix("video/"))
        guard let url = response.url, Self.trustedFile(url), media || isAttachment(url), !name.isEmpty, !name.hasPrefix("."),
              response.expectedContentLength <= Int64(MediaExport.maxBytes) else {
            completionHandler(nil)
            self.download = nil
            failureMessage = "Файл недоступен или слишком большой"
            return
        }
        do {
            let file = try MediaExport.destination(name)
            downloaded = file
            completionHandler(file)
        } catch {
            self.download = nil
            completionHandler(nil)
            failureMessage = "Не удалось сохранить файл"
        }
    }

    func downloadDidFinish(_ download: WKDownload) {
        guard self.download === download else { return }
        self.download = nil
        guard let file = downloaded, let size = try? file.resourceValues(forKeys: [.fileSizeKey]).fileSize,
              (1...MediaExport.maxBytes).contains(size) else {
            removeFile()
            failureMessage = "Файл недоступен или слишком большой"
            return
        }
        share = file
    }

    func download(_ download: WKDownload, didFailWithError error: Error, resumeData: Data?) {
        guard self.download === download else { return }
        self.download = nil
        removeFile()
        failureMessage = "Не удалось загрузить файл"
    }

    func removeFile() {
        if let downloaded {
            try? FileManager.default.removeItem(at: downloaded.deletingLastPathComponent())
            self.downloaded = nil
        }
    }

    func cleanup() {
        drafts.active = false
        liveTimer.stop()
        postPicker.stop()
        exportTask?.cancel()
        download?.cancel()
        download = nil
        removeFile()
        web.stopLoading()
    }
}
