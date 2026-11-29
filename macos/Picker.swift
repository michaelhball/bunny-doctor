import SwiftUI
import WebKit

final class CalendarBrowser: NSObject, ObservableObject, WKNavigationDelegate {
    let web: WKWebView
    override init() {
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .nonPersistent()
        web = WKWebView(frame: .zero, configuration: config)
        super.init()
        web.navigationDelegate = self
    }
    func load(_ value: String) {
        let fallback = URL(string: "https://www.doctolib.de/")!
        let url = URL(string: value)
        web.load(URLRequest(url: url.flatMap { allowed($0) ? $0 : nil } ?? fallback))
    }
    func allowed(_ u: URL) -> Bool {
        u.scheme == "https" && u.host == "www.doctolib.de" && u.port == nil && u.user == nil && u.password == nil
    }
    func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction,
                 decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
        if action.targetFrame?.isMainFrame == false { decisionHandler(.allow); return }
        decisionHandler(action.request.url.map(allowed) == true ? .allow : .cancel)
    }
    @MainActor func selection() async throws -> (String, String) {
        guard let url = web.url, allowed(url), url.path.hasSuffix("/booking/availabilities") else {
            throw AppFailure("Select your doctor and visit details until Doctolib shows the calendar.")
        }
        // Read public calendar resource URLs only. The isolated browser has no shared login.
        let js = """
        performance.getEntriesByType('resource').map(e => e.name).reverse().find(s => {
            const u = new URL(s);
            return u.origin === location.origin && u.pathname === '/availabilities.json';
        }) || ''
        """
        let result = try await web.evaluateJavaScript(js) as? String ?? ""
        return (url.absoluteString, result)
    }
}

struct WebCanvas: NSViewRepresentable {
    let browser: CalendarBrowser
    func makeNSView(context: Context) -> WKWebView { browser.web }
    func updateNSView(_ view: WKWebView, context: Context) {}
}

struct PickerSheet: View {
    @StateObject private var browser = CalendarBrowser()
    let initial: String
    let selected: (String, String) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var message = "Choose your doctor, insurance and visit type, then continue to the available dates."
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack { Text("Choose a calendar").font(.title2.bold()); Spacer()
                Button("Back") { browser.web.goBack() }
                Button("Cancel") { dismiss() }
                Button("Use this calendar") {
                    Task { do {
                        let (link, request) = try await browser.selection()
                        selected(link, request); dismiss()
                    } catch { message = error.localizedDescription } }
                }.buttonStyle(.borderedProminent)
            }
            Text(message).foregroundStyle(.secondary)
            WebCanvas(browser: browser)
        }.padding().frame(minWidth: 760, minHeight: 560)
         .tint(.websitePurple)
         .onAppear { browser.load(initial) }
    }
}
