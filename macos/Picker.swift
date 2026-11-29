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
    @MainActor func selection(for pastedLink: String?) async throws -> (String, String) {
        // Read the page and its public requests together; never use cookies or page form data.
        let js = """
        ({
            page: location.href,
            requests: [...new Set(performance.getEntriesByType('resource').map(e => e.name).filter(s => {
                const u = new URL(s);
                return u.origin === location.origin && u.pathname === '/availabilities.json';
            }))]
        })
        """
        guard let snapshot = try await web.evaluateJavaScript(js) as? [String: Any],
              let address = snapshot["page"] as? String, let url = URL(string: address), allowed(url),
              url.path.hasSuffix("/booking/availabilities"),
              let requests = snapshot["requests"] as? [String] else {
            throw AppFailure("Continue to the page showing appointment dates.")
        }
        let page = bookingLinkWithoutPatientID(address)
        if let pastedLink {
            guard let original = URL(string: pastedLink), original.path == url.path else {
                throw AppFailure("Open the same doctor’s calendar as the pasted link.")
            }
        }
        var profile = Profile()
        profile.bookingURL = pastedLink ?? page
        let reply = try await Engine.run("resolve", profile, calendarRequests: requests, displayedURL: page)
        guard reply.ok, let request = reply.availabilityURL else {
            if reply.kind == "incomplete" {
                throw AppFailure("Waiting for the dates page to load its calendar. Complete any booking questions shown here.")
            }
            throw AppFailure(reply.message ?? "Select your doctor and visit reason to identify the calendar.")
        }
        return (profile.bookingURL, request)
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
    let resolving: Bool
    let selected: (String, String) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var message: String?
    @State private var searching = false
    @State private var completed = false

    @MainActor func capture() async -> Bool {
        guard !completed, !searching else { return completed }
        searching = true
        defer { searching = false }
        do {
            let (link, request) = try await browser.selection(for: resolving ? initial : nil)
            guard !Task.isCancelled, !completed else { return true }
            completed = true
            selected(link, request)
            dismiss()
            return true
        } catch {
            if !Task.isCancelled { message = error.localizedDescription }
            return false
        }
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack { Text(resolving ? "Find calendar details" : "Choose a calendar").font(.title2.bold()); Spacer()
                Button("Back") { browser.web.goBack() }
                Button("Cancel") { completed = true; dismiss() }
                Button("Use this calendar") {
                    Task { _ = await capture() }
                }.buttonStyle(.borderedProminent).disabled(searching)
            }
            Text(message ?? (resolving
                ? "Confirm the same visit type if Doctolib asks. The app will save once it identifies your calendar."
                : "Choose your doctor, insurance and visit type, then continue to the available dates."))
                .foregroundStyle(.secondary)
            WebCanvas(browser: browser)
        }.padding().frame(minWidth: 760, minHeight: 560)
         .tint(.websitePurple)
         .task {
             browser.load(initial)
             guard resolving else { return }
             var attemptsOnDatesPage = 0
             while !completed && !Task.isCancelled {
                 do { try await Task.sleep(nanoseconds: 900_000_000) } catch { return }
                 guard !browser.web.isLoading, browser.web.url?.path.hasSuffix("/booking/availabilities") == true else {
                     attemptsOnDatesPage = 0
                     continue
                 }
                 if attemptsOnDatesPage < 16 {
                     attemptsOnDatesPage += 1
                     if await capture() { return }
                     if attemptsOnDatesPage == 16 {
                         message = "Finish any booking questions, then click Use this calendar to try again."
                     }
                 }
             }
         }
    }
}
