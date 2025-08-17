import Foundation
import WebKit
import CryptoKit

#if canImport(CryptoKit)
import CryptoKit
#endif

struct WebArchiveStore {

    // Where archives live
    private static let folder: URL = {
        let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        let dir  = docs.appendingPathComponent("OfflineWebArchives")
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        print("DEBUG: 📁 WebArchive folder:", dir.path)
        return dir
    }()

    // Always derive the same filename from a *canonical* URL
    private static func archiveURL(for pageURL: URL) -> URL {
        let key = simpleName(for: pageURL)
        return folder.appendingPathComponent(key + ".webarchive")
    }

    static func save(from webView: WKWebView, for pageURL: URL, completion: ((Bool) -> Void)? = nil) {
        webView.createWebArchiveData { (result: Result<Data, Error>) in
            switch result {
            case .success(let data):
                let url = archiveURL(for: pageURL)
                do {
                    try data.write(to: url, options: [.atomic, .completeFileProtectionUnlessOpen])
                    let size = (try? FileManager.default.attributesOfItem(atPath: url.path)[.size] as? NSNumber)?.intValue ?? data.count
                    print("DEBUG: 💾 Saved WEB ARCHIVE:", url.lastPathComponent, "| size:", size, "bytes")
                    completion?(true)
                } catch {
                    print("DEBUG: ❌ WebArchive write failed:", error.localizedDescription)
                    completion?(false)
                }
            case .failure(let e):
                print("DEBUG: ❌ createWebArchiveData failed:", e.localizedDescription)
                completion?(false)
            }
        }
    }

    static func loadIfAvailable(into webView: WKWebView, for pageURL: URL) -> Bool {
        let url = archiveURL(for: pageURL)
        guard FileManager.default.fileExists(atPath: url.path) else {
            print("DEBUG: ℹ️ No webarchive on disk for:", url.path)
            return false
        }
        print("DEBUG: 📦 Loading WEB ARCHIVE:", url.lastPathComponent)
        // Prefer loading the file URL directly
        webView.loadFileURL(url, allowingReadAccessTo: folder)
        return true
    }

    // MARK: - Helpers

    /// Build a stable key for hashing (lowercase host/scheme, drop fragment, normalize path)
//    private static func canonicalKey(for url: URL) -> String {
//        var c = URLComponents(url: url, resolvingAgainstBaseURL: false) ?? URLComponents()
//        c.scheme = c.scheme?.lowercased()
//        c.host   = c.host?.lowercased()
//        c.fragment = nil
//        // normalize path (ensure trailing slash for directory-like paths)
//        var p = c.path
//        if p.isEmpty { p = "/" }
//        c.path = p
//        let s = c.string ?? url.absoluteString
//        return sha256Hex(s)
//    }
//
//    private static func sha256Hex(_ s: String) -> String {
//        #if canImport(CryptoKit)
//        let d = SHA256.hash(data: Data(s.utf8))
//        return d.map { String(format: "%02x", $0) }.joined()
//        #else
//        return fnv64(s)
//        #endif
//    }
//
//    private static func fnv64(_ s: String) -> String {
//        var h = UInt64(1469598103934665603)
//        for b in s.utf8 { h ^= UInt64(b); h &*= 1099511628211 }
//        return String(format: "%016llx", h)
//    }
    
    private static func simpleName(for url: URL) -> String {
        let host = (url.host ?? "page").replacingOccurrences(of: "^www\\.", with: "", options: .regularExpression)
        let last = url.lastPathComponent.isEmpty ? "index" : url.lastPathComponent
        var base = "\(host)_\(last)"
            .replacingOccurrences(of: "[^A-Za-z0-9._-]", with: "_", options: .regularExpression)
        if base.count > 80 { base = String(base.prefix(80)) }       // cap length (optional)
        return base + ".webarchive"
    }
}
