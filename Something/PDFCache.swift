import Foundation
#if canImport(CryptoKit)
import CryptoKit
#endif

final class PDFCache {
    private let folder: URL = {
        let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        let dir = docs.appendingPathComponent("CachedPDFs")
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        print("DEBUG: 📁 PDF cache folder:", dir.path)
        return dir
    }()

    private let userDefault = UserDefaults.standard
    private let session: URLSession = {
        let c = URLSessionConfiguration.default
        c.waitsForConnectivity = true
        c.requestCachePolicy = .reloadIgnoringLocalCacheData
        return URLSession(configuration: c)
    }()

    private func eTagKey(_ u: URL) -> String { "Etag::\(u.absoluteString)" }
    private func latestModifiedKey(_ u: URL) -> String { "LastMod::\(u.absoluteString)" }
    private func localURL(_ u: URL) -> URL {
        folder.appendingPathComponent(sha256Hex(u.absoluteString) + ".pdf")
    }

    func fetch(_ url: URL, completion: @escaping (URL?) -> Void) {
        let local = localURL(url)
        print("DEBUG: ➡️ PDF fetch:", url.absoluteString)

        var req = URLRequest(url: url, timeoutInterval: 30)
        if let e = userDefault.string(forKey: eTagKey(url)) {
            req.setValue(e, forHTTPHeaderField: "If-None-Match")
            print("   ↪︎ If-None-Match:", e)
        }
        if let lm = userDefault.string(forKey: latestModifiedKey(url)) {
            req.setValue(lm, forHTTPHeaderField: "If-Modified-Since")
            print("   ↪︎ If-Modified-Since:", lm)
        }

        session.dataTask(with: req) { data, resp, err in
            if let err {
                let hasLocal = FileManager.default.fileExists(atPath: local.path)
                print("DEBUG: ❌ Network error:", err.localizedDescription, "| local exists:", hasLocal ? "yes" : "no")
                completion(hasLocal ? local : nil)
                return
            }
            guard let http = resp as? HTTPURLResponse else {
                let hasLocal = FileManager.default.fileExists(atPath: local.path)
                print("DEBUG: ⚠️ No HTTP response | local exists:", hasLocal ? "yes" : "no")
                completion(hasLocal ? local : nil)
                return
            }

            let finalURL = resp?.url ?? url
            let finalLocal = self.localURL(finalURL)

            let et = http.header("ETag") ?? "nil"
            let lm = http.header("Last-Modified") ?? "nil"
            print("DEBUG: ⬅️ HTTP", http.statusCode, "| ETag:", et, "| Last-Modified:", lm)

            switch http.statusCode {
            case 200:
                guard let data = data else {
                    let hasLocal = FileManager.default.fileExists(atPath: finalLocal.path)
                    print("DEBUG: ⚠️ Empty body on 200 | local exists:", hasLocal ? "yes" : "no")
                    completion(hasLocal ? finalLocal : nil)
                    return
                }
                do {
                    try data.write(to: finalLocal, options: [.atomic, .completeFileProtectionUnlessOpen])
                    let size = (try? FileManager.default.attributesOfItem(atPath: finalLocal.path)[.size] as? NSNumber)?.intValue ?? data.count
                    print("DEBUG: 💾 Saved PDF locally:", finalLocal.lastPathComponent, "| size:", size, "bytes")
                    if et != "nil" { self.userDefault.setValue(et, forKey: self.eTagKey(finalURL)) }
                    if lm != "nil" { self.userDefault.setValue(lm, forKey: self.latestModifiedKey(finalURL)) }
                    completion(finalLocal)
                } catch {
                    let hasLocal = FileManager.default.fileExists(atPath: finalLocal.path)
                    print("DEBUG: ❌ Write failed:", error.localizedDescription, "| local exists:", hasLocal ? "yes" : "no")
                    completion(hasLocal ? finalLocal : nil)
                }

            case 304:
                print("DEBUG: ♻️ Not Modified — using LOCAL:", finalLocal.lastPathComponent)
                completion(FileManager.default.fileExists(atPath: finalLocal.path) ? finalLocal : nil)

            default:
                let hasLocal = FileManager.default.fileExists(atPath: finalLocal.path)
                print("DEBUG: ⚠️ HTTP", http.statusCode, "— using local if present:", hasLocal ? finalLocal.lastPathComponent : "none")
                completion(hasLocal ? finalLocal : nil)
            }
        }.resume()
    }
    
    func localCopyIfExists(for remote: URL) -> URL? {
        let localPath = localURL(remote)
        return FileManager.default.fileExists(atPath:  localPath.path) ? localPath : nil
    }

    // MARK: helpers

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

private extension HTTPURLResponse {
    func header(_ name: String) -> String? {
        for (k, v) in allHeaderFields {
            if let ks = k as? String, ks.caseInsensitiveCompare(name) == .orderedSame {
                return "\(v)"
            }
        }
        return nil
    }
}

