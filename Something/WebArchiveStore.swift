import Foundation
import WebKit
import CryptoKit

struct WebArchiveStore {

    // Location for all web archives
    private static var folder: URL = {
        let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        let dir = docs.appendingPathComponent("OfflineWebArchives")
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        print("DEBUG: 📁 WebArchive folder:", dir.path)
        return dir
    }()

    // Unique filename per URL (hash keeps it short & safe)
    private static func file(for pageURL: URL) -> URL {
        folder.appendingPathComponent(sha256Hex(pageURL.absoluteString) + ".webarchive")
    }

    static func save(from webView: WKWebView, for pageURL: URL, completion: ((Bool) -> Void)? = nil) {
        webView.createWebArchiveData { (result: Result<Data, Error>) in
            switch result {
            case .success(let data):
                let path = file(for: pageURL)
                do {
                    try data.write(to: path, options: [.atomic, .completeFileProtectionUnlessOpen])
                    let size = (try? FileManager.default.attributesOfItem(atPath: path.path)[.size] as? NSNumber)?.intValue ?? data.count
                    print("DEBUG: 💾 Saved WEB ARCHIVE:", path.lastPathComponent, "| size:", size, "bytes")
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
        let path = file(for: pageURL)
        guard let data = try? Data(contentsOf: path) else {
            print("DEBUG: ℹ️ No webarchive on disk for:", pageURL.absoluteString)
            return false
        }
        print("DEBUG: 📦 Loading WEB ARCHIVE:", path.lastPathComponent, "| bytes:", data.count)
        webView.load(data,
                     mimeType: "application/x-webarchive",
                     characterEncodingName: "UTF-8",
                     baseURL: path.deletingLastPathComponent())
        return true
    }

    // Tiny hash helper (matches the one in PDFCache)
    private static func sha256Hex(_ s: String) -> String {
        if #available(iOS 13.0, *) {
            #if canImport(CryptoKit)
            let d = SHA256.hash(data: Data(s.utf8))
            return d.map { String(format: "%02x", $0) }.joined()
            #else
            return fnv64(s)
            #endif
        } else {
            return fnv64(s)
        }
    }

    private static func fnv64(_ s: String) -> String {
        var h = UInt64(1469598103934665603)
        for b in s.utf8 { h ^= UInt64(b); h &*= 1099511628211 }
        return String(format: "%016llx", h)
    }
}

