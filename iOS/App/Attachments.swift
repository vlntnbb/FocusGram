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
        Self.trustedFile(url) && web.url?.path.hasPrefix("/direct/t/") == true
    }

    func saveVisibleMedia() {
        guard session.rules.options.saveMedia, let page = session.rules.shareURL(web.url),
              ["reel", "reels", "p", "stories"].contains(page.pathComponents.dropFirst().first) else {
            failureMessage = "Открой отдельный пост, ролик или историю"
            return
        }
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
                return best?.currentSrc || best?.src || '';
            })()
            """
        web.evaluateJavaScript(source) { [weak self] value, _ in
            guard let self, self.download == nil, self.downloaded == nil, self.session.rules.shareURL(self.web.url) == page else { return }
            guard let string = value as? String, let file = URL(string: string), Self.trustedFile(file) else {
                self.failureMessage = "Нет прямой ссылки на файл"
                return
            }
            self.web.startDownload(using: URLRequest(url: file)) { [weak self] transfer in
                guard let self, self.download == nil, self.session.rules.shareURL(self.web.url) == page else {
                    transfer.cancel()
                    return
                }
                self.download = transfer
                transfer.delegate = self
            }
        }
    }

    func webView(_ webView: WKWebView, navigationAction: WKNavigationAction, didBecome download: WKDownload) {
        guard self.download == nil && downloaded == nil else { download.cancel(); return }
        self.download = download
        download.delegate = self
    }

    func download(_ download: WKDownload, decideDestinationUsing response: URLResponse, suggestedFilename: String,
                  completionHandler: @escaping (URL?) -> Void) {
        let name = (suggestedFilename as NSString).lastPathComponent
        let type = response.mimeType ?? ""
        let media = session.rules.options.saveMedia && (type.hasPrefix("image/") || type.hasPrefix("video/"))
        guard let url = response.url, Self.trustedFile(url), media || isAttachment(url), !name.isEmpty, !name.hasPrefix("."),
              response.expectedContentLength <= 100_000_000 else {
            completionHandler(nil)
            self.download = nil
            failureMessage = "Файл недоступен или слишком большой"
            return
        }
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        do {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
            let file = directory.appendingPathComponent(name)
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
        share = downloaded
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
        download?.cancel()
        download = nil
        removeFile()
        web.stopLoading()
    }
}
