import Foundation

/// How uploads reach the internet.
struct ProxySettings {
    var mode: String    // "system" | "none" | "custom"
    var type: String    // "http" | "socks"
    var host: String
    var port: Int

    func apply(to config: URLSessionConfiguration) {
        switch mode {
        case "none":
            config.connectionProxyDictionary = ["HTTPEnable": 0, "HTTPSEnable": 0, "SOCKSEnable": 0]
        case "custom" where !host.isEmpty && port > 0:
            if type == "socks" {
                config.connectionProxyDictionary = [
                    "SOCKSEnable": 1, "SOCKSProxy": host, "SOCKSPort": port
                ]
            } else {
                config.connectionProxyDictionary = [
                    "HTTPEnable": 1, "HTTPProxy": host, "HTTPPort": port,
                    "HTTPSEnable": 1, "HTTPSProxy": host, "HTTPSPort": port
                ]
            }
        default:
            break   // "system": URLSession follows the macOS proxy settings by itself
        }
    }
}

/// Uploads an image to freeimage.host and returns a public direct link.
/// Chosen because it works with and without a proxy, needs no account, and
/// gives a direct image URL. The key below is the site's public guest key,
/// published on https://freeimage.host/page/api.
enum ShareUploader {
    private static let endpoint = URL(string: "https://freeimage.host/api/1/upload")!
    private static let guestKey = "6d207e02198a847aa98d0a2a901485a5"
    private static let maxBytes = 60 * 1024 * 1024

    struct UploadError: LocalizedError {
        let message: String
        var errorDescription: String? { message }
    }

    static func canShare(_ url: URL) -> Bool {
        ["png", "jpg", "jpeg", "gif", "webp"].contains(url.pathExtension.lowercased())
    }

    static func upload(fileURL: URL, proxy: ProxySettings) async throws -> String {
        guard canShare(fileURL) else {
            throw UploadError(message: "Only images can be shared.")
        }
        let fileData = try Data(contentsOf: fileURL)
        guard fileData.count <= maxBytes else {
            throw UploadError(message: "Image is too large to share.")
        }

        let boundary = "SnapLens-\(UUID().uuidString)"
        let ext = fileURL.pathExtension.lowercased()
        var body = Data()
        func field(_ name: String, _ value: String) {
            body.append("--\(boundary)\r\nContent-Disposition: form-data; name=\"\(name)\"\r\n\r\n\(value)\r\n"
                .data(using: .utf8)!)
        }
        field("key", guestKey)
        field("action", "upload")
        field("format", "json")
        // Generic file name: the real one is never sent.
        body.append(("--\(boundary)\r\nContent-Disposition: form-data; name=\"source\"; "
            + "filename=\"image.\(ext)\"\r\nContent-Type: application/octet-stream\r\n\r\n")
            .data(using: .utf8)!)
        body.append(fileData)
        body.append("\r\n--\(boundary)--\r\n".data(using: .utf8)!)

        var request = URLRequest(url: endpoint)
        request.httpMethod = "POST"
        request.setValue("multipart/form-data; boundary=\(boundary)", forHTTPHeaderField: "Content-Type")
        request.setValue("SnapLens", forHTTPHeaderField: "User-Agent")

        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = 30
        config.timeoutIntervalForResource = 120
        proxy.apply(to: config)
        let session = URLSession(configuration: config)
        defer { session.finishTasksAndInvalidate() }

        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await session.upload(for: request, from: body)
        } catch {
            throw UploadError(message: "Could not reach the upload server. Check your internet or the proxy in Settings.")
        }
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
        if status == 200,
           let image = json?["image"] as? [String: Any],
           let link = image["url"] as? String, !link.isEmpty {
            return link
        }
        let reason = ((json?["error"] as? [String: Any])?["message"] as? String)
            ?? (json?["status_txt"] as? String)
            ?? "HTTP \(status)"
        throw UploadError(message: "Upload failed: \(reason)")
    }
}
