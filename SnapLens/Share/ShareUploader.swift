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

/// User choices for sharing (from Settings).
struct ShareOptions {
    /// "auto" or a provider id from `ShareUploader.providers`.
    var provider: String = "auto"
    /// When a chosen provider fails, try the others.
    var fallback: Bool = true
    /// Free key from https://api.imgbb.com — ImgBB is skipped without it.
    var imgbbKey: String = ""
}

/// What a successful share gives back.
struct ShareResult {
    let link: String
    let host: String
    /// Link that removes the image from the host (only some hosts give one).
    let deleteURL: String?
}

/// Uploads an image to a free image host and returns a checked public link.
///
/// How it stays fast and reliable:
/// - **Hedged race.** Starts the best host. If it has no answer after a few
///   seconds (or fails), the next host starts too. The first *working* link
///   wins and the other uploads are cancelled.
/// - **Checked links.** Every link is downloaded once before it is returned
///   (freeimage.host once handed out links that were 404).
/// - **Network fallback.** If no host can be reached at all, it tries again
///   on the other network path (proxy <-> direct).
/// - **Memory.** The host that worked last is tried first next time.
/// - No account needed.
enum ShareUploader {
    private static let maxBytes = 30 * 1024 * 1024
    private static let hedgeDelay: UInt64 = 4_000_000_000      // 4 s
    private static let lastHostKey = "shareLastWorkingHost"
    private static let deleteURLsKey = "shareDeleteURLs"

    struct UploadError: LocalizedError {
        let message: String
        var errorDescription: String? { message }
    }

    static func canShare(_ url: URL) -> Bool {
        ["png", "jpg", "jpeg", "gif", "webp"].contains(url.pathExtension.lowercased())
    }

    /// True for links from a host we know is broken, so old saved links
    /// can be dropped and the image uploaded again.
    static func isDeadLink(_ link: String) -> Bool {
        link.contains("://iili.io/")
    }

    // MARK: - Hosts

    private typealias Progress = (Double) -> Void

    private struct Host {
        let id: String
        let name: String
        var needsKey = false
        let upload: (_ file: Data, _ ext: String, _ session: URLSession, _ options: ShareOptions,
                     _ progress: @escaping Progress) async throws -> (link: String, delete: String?)
    }

    /// For the Settings picker: (id, label).
    static var providers: [(id: String, name: String)] {
        hosts.map { ($0.id, $0.needsKey ? "\($0.name) (needs API key)" : $0.name) }
    }

    private static let hosts: [Host] = [
        Host(id: "sxcu", name: "sxcu.net") { data, ext, session, _, progress in
            let json = try await postMultipart(
                to: "https://sxcu.net/api/files/create", session: session,
                fields: [:], fileField: "file", file: data, ext: ext, progress: progress)
            guard let page = json["url"] as? String, !page.isEmpty else {
                throw UploadError(message: (json["error"] as? String) ?? "no link")
            }
            // The page link + extension is the raw image.
            return ("\(page).\(ext)", json["del_url"] as? String)
        },
        Host(id: "pixhost", name: "pixhost.to") { data, ext, session, _, progress in
            let json = try await postMultipart(
                to: "https://api.pixhost.to/images", session: session,
                fields: ["content_type": "0"], fileField: "img", file: data, ext: ext,
                accept: "application/json", progress: progress)
            // Thumb: https://t3.pixhost.to/thumbs/7782/x.png
            // Image: https://img3.pixhost.to/images/7782/x.png
            guard let thumb = json["th_url"] as? String,
                  thumb.contains("/thumbs/"), thumb.hasPrefix("https://t") else {
                throw UploadError(message: (json["error_msg"] as? String) ?? "no link")
            }
            let link = "https://img" + thumb.dropFirst("https://t".count)
                .replacingOccurrences(of: "/thumbs/", with: "/images/")
            return (link, nil)
        },
        Host(id: "pomf", name: "pomf.lain.la") { data, ext, session, _, progress in
            let json = try await postMultipart(
                to: "https://pomf.lain.la/upload.php", session: session,
                fields: [:], fileField: "files[]", file: data, ext: ext, progress: progress)
            guard let files = json["files"] as? [[String: Any]],
                  let link = files.first?["url"] as? String, !link.isEmpty else {
                throw UploadError(message: (json["description"] as? String) ?? "no link")
            }
            return (link, nil)
        },
        Host(id: "imgbb", name: "ImgBB", needsKey: true) { data, ext, session, options, progress in
            let key = options.imgbbKey.trimmingCharacters(in: .whitespaces)
            guard !key.isEmpty else { throw UploadError(message: "no API key in Settings") }
            var comps = URLComponents(string: "https://api.imgbb.com/1/upload")!
            comps.queryItems = [URLQueryItem(name: "key", value: key)]
            let json = try await postMultipart(
                to: comps.url!.absoluteString, session: session,
                fields: [:], fileField: "image", file: data, ext: ext, progress: progress)
            guard let d = json["data"] as? [String: Any],
                  let link = d["url"] as? String, !link.isEmpty else {
                let reason = ((json["error"] as? [String: Any])?["message"] as? String) ?? "no link"
                throw UploadError(message: reason)
            }
            return (link, nil)   // ImgBB's delete link is a web page, not an API
        },
        Host(id: "freeimage", name: "freeimage.host") { data, ext, session, _, progress in
            let json = try await postMultipart(
                to: "https://freeimage.host/api/1/upload", session: session,
                // Site's public guest key, published on https://freeimage.host/page/api
                fields: ["key": "6d207e02198a847aa98d0a2a901485a5",
                         "action": "upload", "format": "json"],
                fileField: "source", file: data, ext: ext, progress: progress)
            guard let image = json["image"] as? [String: Any],
                  let link = image["url"] as? String, !link.isEmpty else {
                let reason = ((json["error"] as? [String: Any])?["message"] as? String)
                    ?? (json["status_txt"] as? String) ?? "no link"
                throw UploadError(message: reason)
            }
            return (link, nil)
        },
    ]

    /// Hosts in try order.
    /// - Auto: last working host first, the rest in default order.
    /// - Chosen host: that one first; the others only if fallback is on.
    /// Hosts that need a key are left out when there is no key.
    private static func orderedHosts(_ options: ShareOptions) -> [Host] {
        let usable = hosts.filter { !$0.needsKey || !options.imgbbKey.trimmingCharacters(in: .whitespaces).isEmpty }
        let firstID = options.provider == "auto"
            ? UserDefaults.standard.string(forKey: lastHostKey)
            : options.provider
        guard let id = firstID, let first = hosts.first(where: { $0.id == id || $0.name == id }) else {
            return usable
        }
        let rest = usable.filter { $0.id != first.id }
        if options.provider != "auto" && !options.fallback { return [first] }
        return [first] + rest
    }

    // MARK: - Network paths

    /// The proxy from Settings first, then the other paths as fallback.
    private static func networkPaths(_ proxy: ProxySettings) -> [ProxySettings] {
        var paths = [proxy]
        for mode in ["system", "none"] where mode != proxy.mode {
            var p = proxy
            p.mode = mode
            paths.append(p)
        }
        return paths
    }

    private static func makeSession(_ proxy: ProxySettings) -> URLSession {
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = 25
        config.timeoutIntervalForResource = 120
        config.httpAdditionalHeaders = ["User-Agent": "SnapLens"]
        config.waitsForConnectivity = false
        proxy.apply(to: config)
        return URLSession(configuration: config)
    }

    private static func pathName(_ p: ProxySettings) -> String {
        switch p.mode {
        case "none": return "direct"
        case "custom": return "custom proxy"
        default: return "system proxy"
        }
    }

    // MARK: - Upload

    /// `progress` gets (host name, 0...1) from the upload that is furthest along.
    static func upload(fileURL: URL, proxy: ProxySettings, options: ShareOptions = ShareOptions(),
                       progress: @escaping (String, Double) -> Void = { _, _ in }) async throws -> ShareResult {
        guard canShare(fileURL) else {
            throw UploadError(message: "Only images can be shared.")
        }
        let fileData = try Data(contentsOf: fileURL)
        guard fileData.count <= maxBytes else {
            throw UploadError(message: "Image is too large to share (max 30 MB).")
        }
        let ext = fileURL.pathExtension.lowercased()

        var report: [String] = []
        for path in networkPaths(proxy) {
            let session = makeSession(path)
            defer { session.finishTasksAndInvalidate() }
            let outcome = await race(data: fileData, ext: ext, session: session, options: options,
                                     progress: progress)
            switch outcome {
            case .success(let result):
                if let host = hosts.first(where: { $0.name == result.host }) {
                    UserDefaults.standard.set(host.id, forKey: lastHostKey)
                }
                if let del = result.deleteURL { saveDeleteURL(del, for: result.link) }
                return result
            case .failure(let failures, let reachedAny):
                report.append("[\(pathName(path))] " + failures.joined(separator: "; "))
                NSLog("SnapLens share: %@ failed: %@", pathName(path), failures.joined(separator: "; "))
                // A host answered on this path, so the network is fine:
                // switching path won't help.
                if reachedAny {
                    throw UploadError(message: "All upload servers failed.\n" + report.joined(separator: "\n"))
                }
            }
        }
        throw UploadError(message: "Could not reach any upload server. Check your internet or the proxy in Settings.\n"
                          + report.joined(separator: "\n"))
    }

    private enum RaceOutcome {
        case success(ShareResult)
        case failure([String], reachedAny: Bool)
    }

    private enum Event {
        case done(ShareResult)
        case failed(host: String, reason: String, reached: Bool)
        case hedge
    }

    /// Hedged race over all hosts on one network path.
    private static func race(data: Data, ext: String, session: URLSession, options: ShareOptions,
                             progress: @escaping (String, Double) -> Void) async -> RaceOutcome {
        var queue = orderedHosts(options)[...]
        // Hedge only in Auto. A chosen host gets its full time; others are
        // tried only after it fails.
        let hedge = options.provider == "auto"
        var failures: [String] = []
        var reachedAny = false
        var running = 0
        let tracker = ProgressTracker(report: progress)

        return await withTaskGroup(of: Event.self) { group in
            func launchNext() {
                guard let host = queue.popFirst() else { return }
                running += 1
                group.addTask {
                    do {
                        let (link, del) = try await host.upload(data, ext, session, options) { f in
                            tracker.update(host.name, f)
                        }
                        guard await linkWorks(link, session: session, fullSize: data.count) else {
                            return .failed(host: host.name, reason: "link did not serve the full image", reached: true)
                        }
                        return .done(ShareResult(link: link, host: host.name, deleteURL: del))
                    } catch let e as UploadError {
                        return .failed(host: host.name, reason: e.message, reached: true)
                    } catch {
                        return .failed(host: host.name, reason: error.localizedDescription, reached: false)
                    }
                }
                if hedge && !queue.isEmpty {
                    group.addTask {
                        try? await Task.sleep(nanoseconds: hedgeDelay)
                        return .hedge
                    }
                }
            }

            launchNext()
            for await event in group {
                switch event {
                case .done(let result):
                    group.cancelAll()
                    return .success(result)
                case .failed(let host, let reason, let reached):
                    running -= 1
                    reachedAny = reachedAny || reached
                    failures.append("\(host): \(reason)")
                    tracker.drop(host)
                    if running == 0 && queue.isEmpty {
                        group.cancelAll()      // stop leftover hedge timers
                        return .failure(failures, reachedAny: reachedAny)
                    }
                    launchNext()               // a failure starts the next host at once
                case .hedge:
                    launchNext()               // slow host: start the next one in parallel
                }
            }
            return .failure(failures, reachedAny: reachedAny)
        }
    }

    /// Reports the progress of the upload that is furthest along, on the main thread.
    private final class ProgressTracker {
        private let lock = NSLock()
        private var values: [String: Double] = [:]
        private let report: (String, Double) -> Void

        init(report: @escaping (String, Double) -> Void) { self.report = report }

        func update(_ host: String, _ value: Double) {
            lock.lock()
            values[host] = value
            let best = values.max { $0.value < $1.value }
            lock.unlock()
            guard let best = best else { return }
            DispatchQueue.main.async { self.report(best.key, best.value) }
        }

        func drop(_ host: String) {
            lock.lock(); values[host] = nil; lock.unlock()
        }
    }

    // MARK: - Link checks

    /// Quick check that a saved link still serves the image.
    static func isAlive(_ link: String, proxy: ProxySettings) async -> Bool {
        if isDeadLink(link) { return false }
        let session = makeSession(proxy)
        defer { session.finishTasksAndInvalidate() }
        return await linkWorks(link, session: session, attempts: 1)
    }

    /// Checks the link really serves the image.
    /// - `fullSize` given (new upload): downloads the WHOLE image and needs the
    ///   exact byte count. A CDN can serve a half-written new upload (seen on
    ///   sxcu: the image looked cut in the browser); this waits until the full
    ///   file is served, and also warms the CDN cache with the complete image.
    /// - No `fullSize` (re-check of a saved link): only the first 1 KB.
    /// A new upload can take a moment to appear, so it retries a few times.
    private static func linkWorks(_ link: String, session: URLSession,
                                  fullSize: Int? = nil, attempts: Int = 4) async -> Bool {
        guard let base = URL(string: link) else { return false }
        for attempt in 0..<attempts {
            if Task.isCancelled { return false }
            if attempt > 0 { try? await Task.sleep(nanoseconds: 1_500_000_000) }
            var request = URLRequest(url: base)
            request.timeoutInterval = fullSize == nil ? 10 : 30
            request.cachePolicy = .reloadIgnoringLocalCacheData
            if fullSize == nil {
                request.setValue("bytes=0-1023", forHTTPHeaderField: "Range")
            }
            guard let (data, response) = try? await session.data(for: request),
                  let http = response as? HTTPURLResponse else { continue }
            let type = (http.value(forHTTPHeaderField: "Content-Type") ?? "").lowercased()
            // 404 pages can still say image/png (freeimage did), so also
            // require a real status and real content.
            guard (200...299).contains(http.statusCode), type.hasPrefix("image/") else { continue }
            if let fullSize = fullSize {
                if data.count == fullSize { return true }
                NSLog("SnapLens share: %@ served %d of %d bytes, retrying", link, data.count, fullSize)
            } else if data.count > 200 {
                return true
            }
        }
        return false
    }

    // MARK: - Remove from web

    static func canDelete(_ link: String) -> Bool { deleteURLs()[link] != nil }

    /// Asks the host to delete the image. Throws if the host refuses.
    static func deleteFromWeb(_ link: String, proxy: ProxySettings) async throws {
        guard let del = deleteURLs()[link], let url = URL(string: del) else {
            throw UploadError(message: "This host has no delete link.")
        }
        var lastError = "not reachable"
        for path in networkPaths(proxy) {
            let session = makeSession(path)
            defer { session.finishTasksAndInvalidate() }
            do {
                let (_, response) = try await session.data(from: url)
                let status = (response as? HTTPURLResponse)?.statusCode ?? 0
                guard (200...299).contains(status) || status == 404 else {   // 404: already gone
                    throw UploadError(message: "HTTP \(status)")
                }
                var all = deleteURLs()
                all[link] = nil
                UserDefaults.standard.set(all, forKey: deleteURLsKey)
                return
            } catch let e as UploadError {
                throw UploadError(message: "Delete failed: \(e.message)")
            } catch {
                lastError = error.localizedDescription
            }
        }
        throw UploadError(message: "Delete failed: \(lastError)")
    }

    private static func deleteURLs() -> [String: String] {
        UserDefaults.standard.dictionary(forKey: deleteURLsKey) as? [String: String] ?? [:]
    }

    private static func saveDeleteURL(_ del: String, for link: String) {
        var all = deleteURLs()
        all[link] = del
        UserDefaults.standard.set(all, forKey: deleteURLsKey)
    }

    // MARK: - Multipart helper

    private final class UploadProgress: NSObject, URLSessionTaskDelegate {
        let onProgress: Progress
        init(_ onProgress: @escaping Progress) { self.onProgress = onProgress }
        func urlSession(_ session: URLSession, task: URLSessionTask, didSendBodyData bytesSent: Int64,
                        totalBytesSent: Int64, totalBytesExpectedToSend: Int64) {
            guard totalBytesExpectedToSend > 0 else { return }
            onProgress(Double(totalBytesSent) / Double(totalBytesExpectedToSend))
        }
    }

    private static func postMultipart(to endpoint: String, session: URLSession,
                                      fields: [String: String], fileField: String,
                                      file: Data, ext: String, accept: String? = nil,
                                      progress: @escaping Progress) async throws -> [String: Any] {
        let boundary = "SnapLens-\(UUID().uuidString)"
        var body = Data()
        for (name, value) in fields {
            body.append("--\(boundary)\r\nContent-Disposition: form-data; name=\"\(name)\"\r\n\r\n\(value)\r\n"
                .data(using: .utf8)!)
        }
        // Generic file name: the real one is never sent.
        let mime = ext == "jpg" ? "image/jpeg" : "image/\(ext)"
        body.append(("--\(boundary)\r\nContent-Disposition: form-data; name=\"\(fileField)\"; "
            + "filename=\"image.\(ext)\"\r\nContent-Type: \(mime)\r\n\r\n").data(using: .utf8)!)
        body.append(file)
        body.append("\r\n--\(boundary)--\r\n".data(using: .utf8)!)

        var request = URLRequest(url: URL(string: endpoint)!)
        request.httpMethod = "POST"
        request.setValue("multipart/form-data; boundary=\(boundary)", forHTTPHeaderField: "Content-Type")
        if let accept = accept { request.setValue(accept, forHTTPHeaderField: "Accept") }

        let (data, response) = try await session.upload(for: request, from: body,
                                                         delegate: UploadProgress(progress))
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else {
            throw UploadError(message: status == 0 ? "no answer" : "HTTP \(status)")
        }
        return json
    }
}
