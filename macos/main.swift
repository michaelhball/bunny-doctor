import AppKit
import Combine
import SwiftUI
import UserNotifications

@MainActor final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate, UNUserNotificationCenterDelegate {
    let store = Store()
    private var item: NSStatusItem!
    private var window: NSWindow?
    private var changes: AnyCancellable?
    func applicationDidFinishLaunching(_ notification: Notification) {
        UNUserNotificationCenter.current().delegate = self
        let main = NSMenu()
        let applicationItem = main.addItem(withTitle: "Appointment Watch", action: nil, keyEquivalent: "")
        let applicationMenu = NSMenu(title: "Appointment Watch")
        applicationMenu.addItem(withTitle: "Quit Appointment Watch", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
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
        changes = store.$profiles.sink { [weak self] profiles in
            guard let button = self?.item.button else { return }
            let active = profiles.filter(\.enabled)
            let failed = active.contains { $0.ok == false }
            let good = !active.isEmpty && active.allSatisfy { $0.ok == true }
            let symbol = failed ? "exclamationmark.circle.fill" : good ? "checkmark.circle.fill" : "calendar"
            let label = failed ? "Check failed" : good ? "Checks successful" : active.isEmpty ? "Paused" : "Waiting for first check"
            let image = NSImage(systemSymbolName: symbol, accessibilityDescription: label)
            if failed || good {
                let tint = NSImage.SymbolConfiguration(paletteColors: [failed ? .systemRed : .systemGreen])
                button.image = image?.withSymbolConfiguration(tint)
                button.image?.isTemplate = false
            } else { button.image = image }
            button.toolTip = "Appointment Watch · \(label) · \(active.count) active"
        }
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
            w.title = "Appointment Watch"
            w.contentView = NSHostingView(rootView: SettingsView(store: store))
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
        let title = NSMenuItem(title: "Appointment Watch", action:nil, keyEquivalent:"")
        menu.addItem(title)
        for p in store.profiles {
            let row = NSMenuItem(title:p.name + (p.enabled && p.ok == false ? " · Check failed" : ""), action:nil, keyEquivalent:"")
            row.image = NSImage(systemSymbolName:p.enabled ? "bell.fill" : "bell.slash", accessibilityDescription:nil)
            let sub = NSMenu()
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
        menu.addItem(.separator())
        menu.addItem(withTitle:"Settings…", action:#selector(settings), keyEquivalent:",").target = self
        menu.addItem(withTitle:"Quit Appointment Watch", action:#selector(NSApplication.terminate(_:)), keyEquivalent:"q")
    }
    func profile(_ sender:NSMenuItem) -> Profile? {
        store.profiles.first { $0.id.uuidString == sender.representedObject as? String }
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
            guard p.canReport, !issueURL(p).absoluteString.contains("doctolib.de"),
                  !issueURL(p).absoluteString.contains("Offline") else { throw AppFailure("Issue draft failed privacy check.") }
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
