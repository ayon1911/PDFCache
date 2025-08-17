import Foundation
#if canImport(CryptoKit)
import CryptoKit
#endif

// Case-insensitive header lookup
private extension HTTPURLResponse {
    nonisolated func header(_ name: String) -> String? {
        for (k, v) in allHeaderFields {
            if let ks = k as? String, ks.caseInsensitiveCompare(name) == .orderedSame {
                return "\(v)"
            }
        }
        return nil
    }
}

/// Actor-based PDF cache with request coalescing (one network call per URL at a time).
actor PDFCache {
    
    // MARK: - Stored state (actor-isolated)
    private let folder: URL
    private let userDefaults: UserDefaults
    private let session: URLSession

    /// DI-friendly init (defaults keep your production behavior the same)
    init(folder: URL? = nil, userDefaults: UserDefaults = .standard, session: URLSession? = nil) {
        self.userDefaults = userDefaults
        self.folder = folder ?? Self.defaultFolder()
        self.session = session ?? Self.defaultSession()
//        if let folder {
//            self.folder = folder
//            try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
//        } else {
//            let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
//            let directory  = docs.appendingPathComponent("CachedPDFs")
//            try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
//            print("📁 PDF cache folder:", directory.path)
//            self.folder = directory
//        }
//        
//        if let session {
//            self.session = session
//        } else {
//            let config = URLSessionConfiguration.default
//            config.waitsForConnectivity = true
//            config.requestCachePolicy = .reloadIgnoringLocalCacheData
//            self.session = URLSession(configuration: config)
//        }
    }
    
    static func defaultFolder() -> URL {
        let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        let directory  = docs.appendingPathComponent("CachedPDFs")
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        print("📁 PDF cache folder:", directory.path)
        return directory
        
    }
    
    static func defaultSession() -> URLSession {
        let config = URLSessionConfiguration.default
        config.waitsForConnectivity = true
        config.requestCachePolicy = .reloadIgnoringLocalCacheData
        return URLSession(configuration: config)
    }

    /// Deduplicate concurrent fetches for the same URL
    private var inFlight: [String: Task<URL?, Never>] = [:]

    // MARK: - Public API

    /// Fetches (or revalidates) a PDF and returns the local file URL.
    /// If already cached and unmodified (304), serves the local copy.
    /// On network error, falls back to local if present.
    func fetch(_ url: URL) async -> URL? {
        let key = url.absoluteString
        if let existing = inFlight[key] { return await existing.value }

        let task = Task<URL?, Never> { [weak self] in
            guard let self else { return nil }
            return await self.fetchInternal(url)
        }
        inFlight[key] = task
        let result = await task.value
        inFlight[key] = nil
        return result
    }

    /// Returns the local file URL if the PDF is already cached (no network).
    func localCopyIfExists(for remote: URL) -> URL? {
        let local = createLocalURL(remote)
        return fileExists(local) ? local : nil
    }

    // MARK: - Internal pipeline

    private func fetchInternal(_ url: URL) async -> URL? {
        print("DEBUG: ➡️ PDF fetch:", url.absoluteString)

        let request = buildRequest(for: url)

        do {
            let (data, response) = try await session.data(for: request)
            guard let http = response as? HTTPURLResponse else {
                return localIfExists(for: url, logPrefix: "DEBUG: ⚠️ No HTTP response")
            }
            let finalURL = response.url ?? url
            return handleHTTP(http: http, data: data, originalURL: url, finalURL: finalURL)
        } catch {
            return localIfExists(for: url, logPrefix: "DEBUG: ❌ Network error: \(error.localizedDescription)")
        }
    }

    // MARK: - Helpers (small, focused)

    /// Build a conditional request with stored ETag / Last-Modified.
    private func buildRequest(for url: URL) -> URLRequest {
        var request = URLRequest(url: url, timeoutInterval: 30)
        if let eTagKeyValue = userDefaults.string(forKey: eTagKey(url)) {
            request.setValue(eTagKeyValue, forHTTPHeaderField: "If-None-Match")
            print("   ↪︎ If-None-Match:", eTagKeyValue)
        }
        if let lastModifiedValue = userDefaults.string(forKey: lastModKey(url)) {
            request.setValue(lastModifiedValue, forHTTPHeaderField: "If-Modified-Since")
            print("   ↪︎ If-Modified-Since:", lastModifiedValue)
        }
        return request
    }

    /// Handle 200/304/other and route to save/fallback.
    private func handleHTTP(http: HTTPURLResponse, data: Data, originalURL: URL, finalURL: URL) -> URL? {
        let eTagHeaderValue = http.header("ETag") ?? "nil"
        let lastModifiedHeaderValue = http.header("Last-Modified") ?? "nil"
        print("DEBUG: ⬅️ HTTP", http.statusCode, "| ETag:", eTagHeaderValue, "| Last-Modified:", lastModifiedHeaderValue)

        let local = createLocalURL(finalURL)

        switch http.statusCode {
        case 200:
            return save(data: data, to: local, ETagString: eTagHeaderValue, lastModified: lastModifiedHeaderValue, finalURL: finalURL)

        case 304:
            print("DEBUG: ♻️ Not Modified — using LOCAL:", local.lastPathComponent)
            return fileExists(local) ? local : nil

        default:
            print("DEBUG: ⚠️ HTTP", http.statusCode, "— using local if present:",
                  fileExists(local) ? local.lastPathComponent : "none")
            return fileExists(local) ? local : nil
        }
    }

    /// Persist bytes and update validators.
    private func save(data: Data, to local: URL, ETagString: String, lastModified: String, finalURL: URL) -> URL? {
        do {
            try data.write(to: local, options: [.atomic, .completeFileProtectionUnlessOpen])
            let size = (try? FileManager.default
                .attributesOfItem(atPath: local.path)[.size] as? NSNumber)?
                .intValue ?? data.count
            
            print("DEBUG: 💾 Saved PDF locally:", local.lastPathComponent, "| size:", size, "bytes")
            
            if ETagString != "nil" { userDefaults.setValue(ETagString, forKey: eTagKey(finalURL)) }
            if lastModified != "nil" { userDefaults.setValue(lastModified, forKey: lastModKey(finalURL)) }
            return local
        } catch {
            print("DEBUG: ❌ Write failed:", error.localizedDescription,
                  "| local exists:", fileExists(local) ? "yes" : "no")
            return fileExists(local) ? local : nil
        }
    }

    /// Fallback to existing local file (if any) with a log prefix.
    private func localIfExists(for url: URL, logPrefix: String) -> URL? {
        let local = createLocalURL(url)
        let exists = fileExists(local)
        print(logPrefix, "| local exists:", exists ? "yes" : "no")
        return exists ? local : nil
    }

    private func fileExists(_ url: URL) -> Bool {
        FileManager.default.fileExists(atPath: url.path)
    }

    // MARK: - Keys & paths

    private func eTagKey(_ u: URL) -> String { "Etag::\(u.absoluteString)" }
    private func lastModKey(_ u: URL) -> String { "LastMod::\(u.absoluteString)" }

    private func createLocalURL(_ u: URL) -> URL {
        folder.appendingPathComponent(sha256Hex(u.absoluteString) + ".pdf")
    }

    private func sha256Hex(_ s: String) -> String {
        #if canImport(CryptoKit)
        if #available(iOS 13.0, *) {
            let d = SHA256.hash(data: Data(s.utf8))
            return d.map { String(format: "%02x", $0) }.joined()
        }
        #endif
        // FNV-1a fallback
        var h = UInt64(1469598103934665603)
        for b in s.utf8 { h ^= UInt64(b); h &*= 1099511628211 }
        return String(format: "%016llx", h)
    }
}
