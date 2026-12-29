import AVFoundation
import UniformTypeIdentifiers
import WebKit

enum MediaExport {
    static let maxBytes = 100_000_000

    static func localBlob(_ url: URL, page: URL?) -> Bool {
        guard url.scheme == "blob", let page, page.scheme == "https",
              let host = page.host, ["instagram.com", "www.instagram.com"].contains(host),
              url.absoluteString.hasPrefix("blob:https://" + host + "/") else { return false }
        return true
    }

    static func destination(_ filename: String) throws -> URL {
        let name = (filename as NSString).lastPathComponent
        guard !name.isEmpty, !name.hasPrefix("."), !name.contains("/") else { throw CocoaError(.fileWriteInvalidFileName) }
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
        return directory.appendingPathComponent(name)
    }

    // Keep the Blob in the isolated world. Only a bounded slice crosses WebKit at a time.
    @MainActor
    static func copyBlob(_ url: URL, from web: WKWebView, document: Bool) async throws -> URL {
        let original = web.url
        guard localBlob(url, page: original) else { throw URLError(.unsupportedURL) }
        let setup = """
            const data = await (await fetch(address)).blob();
            if (!data.size || data.size > limit) return null;
            window.fgTransfer = data;
            return [data.type, String(data.size)];
            """
        guard let meta = try await web.callAsyncJavaScript(setup, arguments: ["address": url.absoluteString, "limit": maxBytes],
                in: nil, contentWorld: .defaultClient) as? [String], meta.count == 2, let size = Int(meta[1]) else {
            throw URLError(.cannotDecodeContentData)
        }
        defer {
            web.evaluateJavaScript("delete window.fgTransfer", in: nil, in: .defaultClient, completionHandler: nil)
        }
        let mime = String(meta[0].prefix(while: { $0 != ";" }))
        guard document || mime.hasPrefix("image/") || mime.hasPrefix("video/") else { throw URLError(.cannotDecodeContentData) }
        let ext = UTType(mimeType: mime)?.preferredFilenameExtension ?? "bin"
        let file = try destination("FocusGram." + ext)
        do {
            try Data().write(to: file)
            let output = try FileHandle(forWritingTo: file)
            defer { try? output.close() }
            let slice = """
                const bytes = new Uint8Array(await window.fgTransfer.slice(offset,offset+196608).arrayBuffer());
                let text = '';
                for (let i=0; i<bytes.length; i+=8192) text += String.fromCharCode(...bytes.subarray(i,i+8192));
                return btoa(text);
                """
            var offset = 0
            while offset < size {
                try Task.checkCancellation()
                guard original == web.url,
                      let encoded = try await web.callAsyncJavaScript(slice, arguments: ["offset": offset],
                          in: nil, contentWorld: .defaultClient) as? String,
                      let data = Data(base64Encoded: encoded), !data.isEmpty, data.count <= size - offset else {
                    throw URLError(.cannotDecodeContentData)
                }
                try output.write(contentsOf: data)
                offset += data.count
            }
            return file
        } catch {
            try? FileManager.default.removeItem(at: file.deletingLastPathComponent())
            throw error
        }
    }

    static func exportStream(_ url: URL) async throws -> URL {
        let asset = AVURLAsset(url: url)
        guard try await !asset.load(.hasProtectedContent), try await asset.load(.isExportable),
              let exporter = AVAssetExportSession(asset: asset, presetName: AVAssetExportPresetPassthrough),
              exporter.supportedFileTypes.contains(.mp4) else { throw URLError(.cannotDecodeContentData) }
        let file = try destination("FocusGram.mp4")
        exporter.fileLengthLimit = Int64(maxBytes)
        do {
            if #available(iOS 18, *) {
                try await exporter.export(to: file, as: .mp4)
            } else {
                exporter.outputURL = file
                exporter.outputFileType = .mp4
                await exporter.export()
                guard exporter.status == .completed else { throw URLError(.cannotDecodeContentData) }
            }
            return file
        } catch {
            try? FileManager.default.removeItem(at: file.deletingLastPathComponent())
            throw error
        }
    }
}
