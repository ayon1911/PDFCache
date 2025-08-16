import UIKit
import WebKit

final class WebViewController: UIViewController {

    // 👉 Set your starting page (the one you want offline)
    private let START_URL = URL(string: "https://www.dkv-mobility.com/en/privacy/")!
    private let pdfCache = PDFCache()
    
    private lazy var webView: WKWebView = {
        let config = WKWebViewConfiguration()
        let wv = WKWebView(frame: .zero, configuration: config)
        wv.navigationDelegate = self
        wv.uiDelegate = self
        wv.allowsBackForwardNavigationGestures = true
        return wv
    }()

    override func viewDidLoad() {
        super.viewDidLoad()
        title = "Web + PDF Cache"
        view.backgroundColor = .systemBackground

        view.addSubview(webView)
        webView.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            webView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            webView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            webView.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor),
            webView.bottomAnchor.constraint(equalTo: view.bottomAnchor)
        ])

        // Offline? Load saved snapshot. Otherwise load live.
        if !NetworkReachability.isConnected,
           WebArchiveStore.loadIfAvailable(into: webView, for: START_URL) {
            print("DEBUG: 📦 Loaded OFFLINE snapshot for:", START_URL.absoluteString)
        } else {
            print("DEBUG: ➡️ Loading LIVE page:", START_URL.absoluteString)
            webView.load(URLRequest(url: START_URL))
        }
    }
}

// MARK: - WKNavigationDelegate
extension WebViewController: WKNavigationDelegate {

    func webView(_ webView: WKWebView, didStartProvisionalNavigation navigation: WKNavigation!) {
        print("DEBUG: 🌐 didStart:", webView.url?.absoluteString ?? "(nil)")
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        let current = webView.url?.absoluteString ?? "(nil)"
        print("DEBUG: ✅ didFinish:", current)

        // Save/refresh a web archive snapshot ONLY for the START_URL
        if NetworkReachability.isConnected,
           webView.url?.path == START_URL.path,
           webView.url?.host?.lowercased() == START_URL.host?.lowercased() {
            WebArchiveStore.save(from: webView, for: START_URL)
        }

        // Prefetch first-level PDFs so they’re ready offline
        prefetchFirstLevelPDFs(from: webView)
    }

    func webView(_ webView: WKWebView,
                 decidePolicyFor navigationAction: WKNavigationAction,
                 decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {

        guard let link = navigationAction.request.url else {
            decisionHandler(.allow); return
        }

        // Handle target="_blank" inside same webview
        if navigationAction.targetFrame == nil {
            print("DEBUG: ↗️ target=_blank; opening in same webview:", link.absoluteString)
            webView.load(navigationAction.request)
            decisionHandler(.cancel)
            return
        }

        // Intercept only remote PDFs; let file:// PDFs (from snapshot) load naturally
        if ["http","https"].contains(link.scheme?.lowercased() ?? ""),
           link.pathExtension.lowercased() == "pdf" {
            print("DEBUG: 📄 Intercepted PDF tap:", link.absoluteString)
            decisionHandler(.cancel)
            pdfCache.fetch(link) { localURL in
                DispatchQueue.main.async {
                    if let localURL {
                        print("DEBUG: 👀 Opening PDF from LOCAL cache:",
                              localURL.lastPathComponent, "|", localURL.path)
                        webView.loadFileURL(localURL, allowingReadAccessTo: localURL.deletingLastPathComponent())
                    } else {
                        print("DEBUG: 🌩️ No local cache. Opening REMOTE PDF:", link.absoluteString)
                        webView.load(URLRequest(url: link))
                    }
                }
            }
        } else {
            decisionHandler(.allow)
        }
    }

    /// Finds first-level PDF anchors and warms the cache.
    private func prefetchFirstLevelPDFs(from webView: WKWebView) {
        let js = """
        (() => Array.from(document.querySelectorAll('a[href]'))
          .map(a => a.href)
          .filter(h => /(\\.pdf)(\\?|#|$)/i.test(h)))();
        """
        webView.evaluateJavaScript(js) { result, _ in
            guard let list = result as? [String] else { return }
            print("DEBUG: 🔎 Prefetch found \(list.count) PDF link(s).")
            list.compactMap(URL.init(string:)).forEach { url in
                print("   ↪︎ warming:", url.absoluteString)
                self.pdfCache.fetch(url) { local in
                    if let local { print("DEBUG: ✅ warmed (LOCAL ready):", local.lastPathComponent) }
                    else { print("DEBUG: ⚠️ warm skipped:", url.absoluteString) }
                }
            }
        }
    }
}

// MARK: - WKUIDelegate (optional: basic alerts)
extension WebViewController: WKUIDelegate {
    func webView(_ webView: WKWebView,
                 runJavaScriptAlertPanelWithMessage message: String,
                 initiatedByFrame frame: WKFrameInfo,
                 completionHandler: @escaping () -> Void) {
        let ac = UIAlertController(title: nil, message: message, preferredStyle: .alert)
        ac.addAction(UIAlertAction(title: "OK", style: .default) { _ in completionHandler() })
        present(ac, animated: true)
    }
}
