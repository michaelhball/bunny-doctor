import AppKit
import Combine
import Sparkle
import SwiftUI
import UserNotifications

@MainActor final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate, @preconcurrency SPUStandardUserDriverDelegate, SPUUpdaterDelegate, UNUserNotificationCenterDelegate {
    let store = Store()
    private var item: NSStatusItem!
    private var window: NSWindow?
    private lazy var updater = SPUStandardUpdaterController(startingUpdater: false, updaterDelegate: self, userDriverDelegate: self)
    private enum VersionStatus {
        case unchecked, current, preview, unavailable, noCompatibleUpdate, skipped
        case update(String)
    }
    private var versionStatus = VersionStatus.unchecked { didSet { refreshVersionRow() } }
    private var versionRow: NSMenuItem?
    private var availabilityObservation: AnyCancellable?
    private var releaseLookup: Task<Void, Never>?
    private var checkingUpdates = false
    func applicationDidFinishLaunching(_ notification: Notification) {
        UNUserNotificationCenter.current().delegate = self
        let main = NSMenu()
        let applicationItem = main.addItem(withTitle: "bunny doctor", action: nil, keyEquivalent: "")
        let applicationMenu = NSMenu(title: "bunny doctor")
        applicationMenu.addItem(withTitle: "Settings…", action: #selector(settings), keyEquivalent: ",").target = self
        applicationMenu.addItem(.separator())
        applicationMenu.addItem(withTitle: "Quit bunny doctor", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        applicationItem.submenu = applicationMenu
        let editItem = main.addItem(withTitle: "Edit", action: nil, keyEquivalent: "")
        let edit = NSMenu(title: "Edit")
        edit.addItem(withTitle: "Cut", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        edit.addItem(withTitle: "Copy", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        edit.addItem(withTitle: "Paste", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        edit.addItem(withTitle: "Select All", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        editItem.submenu = edit
        NSApp.mainMenu = main
        item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        let menu = NSMenu()
        menu.delegate = self
        item.menu = menu
        let icon = NSImage(named: "MenuBarIcon")
        icon?.size = NSSize(width: 18, height: 18)
        icon?.accessibilityDescription = "bunny doctor"
        icon?.isTemplate = true
        item.button?.image = icon
        item.button?.toolTip = "bunny doctor"
        updater.startUpdater()
        let engine = updater.updater
        availabilityObservation = engine.publisher(for: \.canCheckForUpdates)
            .combineLatest(engine.publisher(for: \.sessionInProgress), engine.publisher(for: \.automaticallyChecksForUpdates))
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in self?.refreshVersionRow() }
        if engine.automaticallyChecksForUpdates { engine.checkForUpdatesInBackground() }
        store.begin()
        if store.profiles.isEmpty || store.problem != nil { settings() }
    }
    func applicationDidBecomeActive(_ notification: Notification) {
        Task { await store.refreshNotificationPermission() }
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        settings()
        return true
    }
    @objc func settings() {
        if window == nil {
            let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 850, height: 635),
                             styleMask: [.titled, .closable, .miniaturizable, .resizable],
                             backing: .buffered, defer: false)
            w.title = "bunny doctor"
            w.contentView = NSHostingView(rootView: SettingsView(store: store, updater: updater.updater, checkForUpdates: checkForUpdates))
            w.isReleasedWhenClosed = false
            w.setFrameAutosaveName("AppointmentWatchSettings")
            w.center()
            window = w
        }
        NSApp.activate(ignoringOtherApps: true)
        window?.makeKeyAndOrderFront(nil)
    }
    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        for p in store.profiles {
            let status: (label: String, symbol: String, color: NSColor?)
            if !p.enabled {
                status = ("Paused", "pause.circle", nil)
            } else {
                switch p.ok {
                case true: status = ("Last check succeeded", "circle.fill", .systemGreen)
                case false: status = ("Last check failed", "circle.fill", .systemRed)
                default: status = ("Waiting for first check", "clock", nil)
                }
            }
            let row = NSMenuItem(title: p.name, action: nil, keyEquivalent: "")
            let image = NSImage(systemSymbolName: status.symbol, accessibilityDescription: nil)
            if let color = status.color {
                let dot = image?.withSymbolConfiguration(NSImage.SymbolConfiguration(paletteColors: [color]))
                dot?.isTemplate = false
                row.image = dot
            } else { row.image = image }
            row.toolTip = status.label
            row.setAccessibilityLabel("\(p.name), \(status.label)")
            let sub = NSMenu()
            if let guidance = p.failureGuidance {
                let hint = sub.addItem(withTitle: guidance, action: nil, keyEquivalent: "")
                hint.isEnabled = false
                if p.canReport {
                    let report = sub.addItem(withTitle: "Review report on GitHub…", action: #selector(reportFailure(_:)), keyEquivalent: "")
                    report.target = self
                    report.representedObject = p.id.uuidString
                }
                sub.addItem(.separator())
            }
            let toggle = sub.addItem(withTitle:p.enabled ? "Pause monitoring" : "Start monitoring",
                                     action:#selector(toggle(_:)), keyEquivalent:"")
            toggle.target = self; toggle.representedObject = p.id.uuidString
            toggle.isEnabled = !store.busy.contains(p.id)
            sub.autoenablesItems = false
            let edit = sub.addItem(withTitle:"Settings…", action:#selector(edit(_:)), keyEquivalent:"")
            edit.target = self; edit.representedObject = p.id.uuidString
            let open = sub.addItem(withTitle:"Open booking calendar", action:#selector(openPage(_:)), keyEquivalent:"")
            open.target = self; open.representedObject = p.id.uuidString
            menu.addItem(row); menu.setSubmenu(sub, for:row)
        }
        if !store.profiles.isEmpty { menu.addItem(.separator()) }
        menu.addItem(withTitle:"Settings…", action:#selector(settings), keyEquivalent:",").target = self
        let row = NSMenuItem()
        versionRow = row
        menu.addItem(row)
        refreshVersionRow()
        menu.addItem(withTitle:"Quit bunny doctor", action:#selector(NSApplication.terminate(_:)), keyEquivalent:"q")
    }
    private func refreshVersionRow() {
        guard let row = versionRow else { return }
        let engine = updater.updater
        var action: Selector?
        let title: String
        switch versionStatus {
        case .unchecked:
            title = engine.sessionInProgress ? "Checking version…" :
                (engine.automaticallyChecksForUpdates ? "Version not checked" : "Automatic updates off")
        case .current: title = "Up to date"
        case .preview: title = "No public release yet"
        case .unavailable: title = "Couldn’t check version"
        case .noCompatibleUpdate: title = "No compatible update"
        case .skipped: title = "Update skipped"
        case .update(let version):
            title = "Update to \(version)…"
            if engine.canCheckForUpdates { action = #selector(installAvailableUpdate) }
        }
        let info = Bundle.main.infoDictionary ?? [:]
        let installed = "\(info["CFBundleShortVersionString"] as? String ?? "?") (\(info["CFBundleVersion"] as? String ?? "?"))"
        row.title = title
        row.action = action
        row.target = self
        row.isEnabled = action != nil
        if #available(macOS 14.0, *) {
            row.badge = NSMenuItemBadge(string: installed)
        } else {
            row.title += "  ·  \(installed)"
        }
        row.setAccessibilityLabel("\(title). Installed version \(installed)")
    }
    @objc private func installAvailableUpdate() {
        if case .update = versionStatus, updater.updater.canCheckForUpdates { updater.checkForUpdates(nil) }
    }
    func updater(_ updater: SPUUpdater, didFindValidUpdate item: SUAppcastItem) {
        releaseLookup?.cancel()
        versionStatus = .update(item.displayVersionString)
    }
    func updaterDidNotFindUpdate(_ updater: SPUUpdater, error: Error) {
        releaseLookup?.cancel()
        let reason = (error as NSError).userInfo[SPUNoUpdateFoundReasonKey] as? NSNumber
        switch reason.flatMap({ SPUNoUpdateFoundReason(rawValue: $0.int32Value) }) {
        case .onLatestVersion, .onNewerThanLatestVersion: versionStatus = .current
        case .systemIsTooOld, .systemIsTooNew, .hardwareDoesNotSupportARM64: versionStatus = .noCompatibleUpdate
        default: versionStatus = .unavailable
        }
    }
    func updater(_ updater: SPUUpdater, userDidMake choice: SPUUserUpdateChoice, forUpdate item: SUAppcastItem, state: SPUUserUpdateState) {
        if choice == .skip { versionStatus = .skipped }
    }
    func updater(_ updater: SPUUpdater, didAbortWithError error: Error) {
        let failure = error as NSError
        if failure.domain == SUSparkleErrorDomain {
            // The no-update delegate supplies a more precise reason. Deferring an
            // installation also leaves the previously verified update available.
            switch SUError(rawValue: Int32(clamping: failure.code)) {
            case .noUpdateError, .installationCanceledError, .installationAuthorizeLaterError: return
            default: break
            }
        }
        versionStatus = .unavailable
        releaseLookup?.cancel()
        if isPreviewBuild && updater.automaticallyChecksForUpdates {
            releaseLookup = Task {
                if await noPublicRelease(), !Task.isCancelled { versionStatus = .preview }
            }
        }
    }
    var supportsGentleScheduledUpdateReminders: Bool { true }
    func standardUserDriverWillHandleShowingUpdate(_ handleShowingUpdate: Bool, forUpdate update: SUAppcastItem,
                                                   state: SPUUserUpdateState) {
        versionStatus = .update(update.displayVersionString)
    }
    private var isPreviewBuild: Bool {
        (Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String)?.hasPrefix("0.0.") == true
    }
    private func noPublicRelease() async -> Bool {
        let url = URL(string: "https://api.github.com/repos/michaelhball/bunny-doctor/releases/latest")!
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 8)
        request.httpMethod = "HEAD"
        let response = try? await URLSession.shared.data(for: request).1
        return (response as? HTTPURLResponse)?.statusCode == 404
    }
    private func checkForUpdates() {
        guard !checkingUpdates, updater.updater.canCheckForUpdates else { return }
        checkingUpdates = true
        Task {
            defer { checkingUpdates = false }
            if isPreviewBuild, await noPublicRelease() {
                versionStatus = .preview
                let alert = NSAlert()
                alert.messageText = "No public release yet"
                alert.informativeText = "Updates will appear here once the first release is published."
                NSApp.activate(ignoringOtherApps: true)
                alert.runModal()
            } else if updater.updater.canCheckForUpdates {
                updater.checkForUpdates(nil)
            }
        }
    }
    func profile(_ sender:NSMenuItem) -> Profile? {
        store.profiles.first { $0.id.uuidString == sender.representedObject as? String }
    }
    @objc func reportFailure(_ sender: NSMenuItem) {
        if let p = profile(sender), p.canReport { NSWorkspace.shared.open(issueURL(p)) }
    }
    @objc func toggle(_ sender:NSMenuItem) { if let p=profile(sender) { store.toggle(p) } }
    @objc func edit(_ sender:NSMenuItem) { store.selection = profile(sender)?.id; settings() }
    @objc func openPage(_ sender:NSMenuItem) { if let p=profile(sender) { openCalendar(p) } }
    func openCalendar(_ p:Profile) {
        if let u=URL(string:p.bookingURL), u.scheme == "https", u.host == "www.doctolib.de",
           u.user == nil, u.password == nil, u.port == nil { NSWorkspace.shared.open(u) }
    }
    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse,
                                            withCompletionHandler completionHandler: @escaping () -> Void) {
        let id = response.notification.request.content.userInfo["profile"] as? String
        Task { @MainActor in
            if let p = store.profiles.first(where: { $0.id.uuidString == id }) { openCalendar(p) }
            completionHandler()
        }
    }
    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification,
                                            withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void) {
        completionHandler([.banner, .sound])
    }
}

@main struct Launcher {
@MainActor static func main() {
    umask(0o077)
if CommandLine.arguments.contains("--notify") {
    Task {
        do {
            let event = try JSONDecoder().decode(Event.self, from: FileHandle.standardInput.readDataToEndOfFile())
            let center = UNUserNotificationCenter.current()
            let auth = await center.notificationSettings().authorizationStatus
            guard auth == .authorized || auth == .provisional else { exit(1) }
            let content = UNMutableNotificationContent()
            content.title = event.title
            content.body = event.message
            content.userInfo = ["profile": event.profile.uuidString]
            content.sound = .default
            try await center.add(UNNotificationRequest(identifier: UUID().uuidString, content: content, trigger: nil))
            exit(0)
        } catch { exit(1) }
    }
    RunLoop.main.run()
} else if CommandLine.arguments.contains("--smoke-test") {
    var p = Profile()
    p.name = "Offline test"
    p.bookingURL = "https://www.doctolib.de/test/booking/availabilities?placeId=practice-1&motiveIds%5B%5D=2&agenda_ids%5B%5D=3"
    Task {
        do {
            guard let menuIcon = NSImage(named: "MenuBarIcon"), menuIcon.isValid,
                  let appIcon = NSImage(named: "AppIcon"), appIcon.isValid else {
                throw AppFailure("The app icon or menu bar icon could not be loaded.")
            }
            let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            defer { try? FileManager.default.removeItem(at: directory) }
            let store = Store(directory: directory)
            var second = Profile()
            second.name = "Paused example"
            try store.put(second)
            p.enabled = true
            p.record(Reply(ok: false, kind: "calendar"))
            guard !p.canReport else { throw AppFailure("One failure should be silent.") }
            p.record(Reply(ok: false, kind: "connection"))
            guard !p.canReport else { throw AppFailure("Connectivity should not prompt a report.") }
            p.record(Reply(ok: false, kind: "calendar"))
            guard !p.canReport else { throw AppFailure("An internet failure should interrupt the reportable streak.") }
            p.record(Reply(ok: false, kind: "calendar"))
            guard p.canReport, !issueURL(p).absoluteString.contains("doctolib.de"),
                  !issueURL(p).absoluteString.contains("Offline") else { throw AppFailure("Issue draft failed privacy check.") }
            p.result = "HTTP Error 503: private content with a patient@example.com address"
            let reportBody = URLComponents(url: issueURL(p), resolvingAgainstBaseURL: false)?
                .queryItems?.first(where: { $0.name == "body" })?.value ?? ""
            guard reportBody.contains("HTTP 503"), !reportBody.contains("private"), !reportBody.contains("@") else {
                throw AppFailure("An HTTP diagnostic should export only the status code.")
            }
            p.result = "Unexpected private URL: " + p.bookingURL
            guard !issueURL(p).absoluteString.contains("doctolib.de") else { throw AppFailure("Raw error leaked into report.") }
            try store.put(p)
            let restored = Store(directory: directory)
            guard restored.profiles == [second, p], !second.enabled else { throw AppFailure("Config persistence failed.") }
            p.record(Reply(ok: true))
            guard !p.canReport, p.failures == 0 else { throw AppFailure("Recovery did not clear the failure count.") }
            let privateLink = p.bookingURL + "&masterPatientUuid=fictional&patientUuid=example"
            guard bookingLinkWithoutPatientID(privateLink) == p.bookingURL else {
                throw AppFailure("Pasting must preserve calendar filters and remove patient IDs.")
            }
            let response = try await Engine.run("validate", p)
            print(response.ok ? "Bundled checker OK" : response.message ?? "Invalid config")
            exit(response.ok ? 0 : 1)
        } catch { print(error.localizedDescription); exit(1) }
    }
    RunLoop.main.run()
} else {
    let app = NSApplication.shared
    let delegate = AppDelegate()
    app.delegate = delegate
    app.setActivationPolicy(.accessory)
    withExtendedLifetime(delegate) { app.run() }
}
}
}
