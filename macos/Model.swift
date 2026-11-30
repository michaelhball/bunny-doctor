import AppKit
import Foundation
import Security
import UserNotifications

struct Profile: Codable, Identifiable, Equatable {
    var id = UUID()
    var name = ""
    var bookingURL = ""
    var availabilityURL = ""
    var fixed = false
    var days = 14
    var startDate = Day.string(Date())
    var endDate = Day.string(Calendar.current.date(byAdding: .day, value: 14, to: Date())!)
    var notice = 0
    var interval = 15
    var enabled = false
    var campaign = UUID().uuidString
    var mail = false
    var host = "smtp.gmail.com"
    var port = 465
    var username = ""
    var recipient = ""
    var checked: Date?
    var result: String?
    var ok: Bool?
    var failures: Int?
    var kind: String?

    var nonConnectionFailures: Int?

    var calendarSummary: (provider: String, details: String) {
        let booking = URLComponents(string: bookingURL)
        let path = booking?.percentEncodedPath.split(separator: "/") ?? []
        let profile = path.suffix(2) == ["booking", "availabilities"] ? Array(path.dropLast(2)) : []
        func display(_ slug: Substring) -> String {
            (slug.removingPercentEncoding ?? String(slug)).replacingOccurrences(of: "-", with: " ").capitalized
        }
        let provider = profile.last.map(display) ?? "Doctolib calendar"
        let filters = (booking?.queryItems ?? []) + (URLComponents(string: availabilityURL)?.queryItems ?? [])
        func selection(_ keys: String...) -> String? {
            filters.first { keys.contains($0.name) && $0.value?.isEmpty == false }?.value
        }
        var details: [String] = []
        if profile.count >= 3 { details.append(display(profile[profile.count - 2])) }
        if profile.isEmpty, let id = selection("placeId", "pid", "practice_ids") {
            details.append("Practice " + id.replacingOccurrences(of: "practice-", with: ""))
        }
        switch selection("insuranceSector", "insurance_sector", "patient_insurance_sector") {
        case "private": details.append("Private insurance")
        case "public", "statutory": details.append("Statutory insurance")
        default: break
        }
        switch selection("isNewPatient", "new_patient") {
        case "true": details.append("New patient")
        case "false": details.append("Returning patient")
        default: break
        }
        if selection("telehealth") == "true" { details.append("Video visit") }
        return (provider, details.joined(separator: " · "))
    }

    private var reportableStreak: Int {
        guard ok == false, kind != "connection" else { return 0 }
        // Older configs only recorded the category of their most recent failure.
        return nonConnectionFailures ?? 1
    }

    var canReport: Bool { enabled && reportableStreak >= 2 }

    var failureGuidance: String? {
        guard enabled, ok == false else { return nil }
        if kind == "connection" { return "Check your internet connection. Monitoring retries automatically." }
        if canReport { return "Checks keep failing. You can report this while monitoring retries." }
        return "Monitoring will retry automatically. No action needed yet."
    }

    mutating func copyMonitoringState(from other: Profile) {
        enabled = other.enabled
        campaign = other.campaign
        checked = other.checked
        result = other.result
        ok = other.ok
        nonConnectionFailures = other.nonConnectionFailures
        failures = other.failures
        kind = other.kind
    }

    func hasEdits(comparedTo saved: Profile) -> Bool {
        var copy = self
        copy.copyMonitoringState(from: saved)
        return copy != saved
    }

    mutating func record(_ reply: Reply) {
        checked = Date()
        result = reply.message
        nonConnectionFailures = reply.ok || reply.kind == "connection" ? 0 : reportableStreak + 1
        ok = reply.ok
        failures = reply.ok ? 0 : (failures ?? 0) + 1
        kind = reply.kind
    }
}

func bookingLinkWithoutPatientID(_ text: String) -> String {
    guard var url = URLComponents(string: text), let items = url.percentEncodedQueryItems else { return text }
    let publicItems = items.filter {
        let key = ($0.name.removingPercentEncoding ?? $0.name).lowercased()
        return key != "masterpatientuuid" && key != "patientuuid"
    }
    guard publicItems.count != items.count else { return text }
    url.percentEncodedQueryItems = publicItems.isEmpty ? nil : publicItems
    return url.string ?? text
}

enum Day {
    static var formatter: DateFormatter {
        let f = DateFormatter()
        f.calendar = Calendar(identifier: .gregorian)
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = .current
        f.dateFormat = "yyyy-MM-dd"
        return f
    }
    static func string(_ date: Date) -> String { formatter.string(from: date) }
}

struct AppFailure: LocalizedError {
    var errorDescription: String?
    init(_ message: String) { errorDescription = message }
}

enum Password {
    static func query(_ p: Profile) -> [String: Any] {
        [kSecClass as String: kSecClassGenericPassword,
         kSecAttrService as String: "migs-doctolib.menu." + p.id.uuidString + "." + p.host.lowercased(),
         kSecAttrAccount as String: p.username]
    }
    static func read(_ p: Profile) throws -> String {
        var q = query(p)
        q[kSecReturnData as String] = true
        var item: CFTypeRef?
        let status = SecItemCopyMatching(q as CFDictionary, &item)
        guard status == errSecSuccess, let data = item as? Data,
              let value = String(data: data, encoding: .utf8) else {
            throw AppFailure("Email password unavailable in Keychain. Open this config’s email settings.")
        }
        return value
    }
    static func save(_ value: String, for p: Profile) throws {
        let q = query(p)
        let fields = [kSecValueData as String: Data(value.utf8)]
        var code = SecItemUpdate(q as CFDictionary, fields as CFDictionary)
        if code == errSecItemNotFound {
            var entry = q.merging(fields) { _, new in new }
            entry[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
            code = SecItemAdd(entry as CFDictionary, nil)
        }
        guard code == errSecSuccess else { throw AppFailure("Keychain could not save the email password (\(code)).") }
    }
}

struct Event: Codable { let title: String; let message: String; let profile: UUID }
struct Reply: Codable { let ok: Bool; var message: String?; var kind: String?; var failures: Int?; var availabilityURL: String? }
struct Request: Encodable { let command: String; let profile: Profile; let password: String?; let calendarRequests: [String]?; let displayedURL: String? }

enum Engine {
    static func run(_ command: String, _ profile: Profile, password: String? = nil, calendarRequests: [String]? = nil, displayedURL: String? = nil) async throws -> Reply {
        try await Task.detached {
            guard let resources = Bundle.main.resourceURL else { throw AppFailure("App resources are missing.") }
            let secret = try ((command == "email" || command == "check") && profile.mail) ? (password ?? Password.read(profile)) : nil
            let data = try JSONEncoder().encode(Request(command: command, profile: profile, password: secret, calendarRequests: calendarRequests, displayedURL: displayedURL))
            let proc = Process(), input = Pipe(), output = Pipe()
            proc.executableURL = resources.appendingPathComponent("python/bin/python3")
            proc.arguments = ["-I", "-B", resources.appendingPathComponent("checker/bridge.py").path]
            proc.standardInput = input
            proc.standardOutput = output
            proc.standardError = FileHandle.nullDevice
            try proc.run()
            try input.fileHandleForWriting.write(contentsOf: data)
            try input.fileHandleForWriting.close()
            let response = output.fileHandleForReading.readDataToEndOfFile()
            proc.waitUntilExit()
            guard proc.terminationStatus == 0 else { throw AppFailure("The bundled checker could not run.") }
            return try JSONDecoder().decode(Reply.self, from: response)
        }.value
    }
}

enum AlertPermission {
    case unknown, requesting, allowed, unavailable
}

@MainActor final class Store: ObservableObject {
    @Published var profiles: [Profile] = []
    @Published var busy = Set<UUID>()
    @Published private(set) var alertPermission = AlertPermission.unknown
    private var permissionRevision = 0
    private let requestPermission: () async -> Bool
    private let runCheck: (Profile) async throws -> Reply
    @Published var problem: String?
    @Published var selection: UUID?
    let file: URL
    private var timer: Timer?
    private var healthyStorage = true

    init(directory: URL? = nil, requestPermission: @escaping () async -> Bool = {
        (try? await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound])) ?? false
    }, runCheck: @escaping (Profile) async throws -> Reply = { try await Engine.run("check", $0) }) {
        self.requestPermission = requestPermission
        self.runCheck = runCheck
        let parent = directory ?? FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support/Migs Doctolib")
        file = parent.appendingPathComponent("profiles.json")
        do {
            try FileManager.default.createDirectory(at: parent, withIntermediateDirectories: true,
                                                    attributes: [.posixPermissions: 0o700])
            try Self.verifyPrivate(parent, type: .typeDirectory)
            if (try? FileManager.default.attributesOfItem(atPath: file.path)) != nil {
                try Self.verifyPrivate(file, type: .typeRegular)
                profiles = try JSONDecoder().decode([Profile].self, from: Data(contentsOf: file))
                for i in profiles.indices {
                    profiles[i].bookingURL = bookingLinkWithoutPatientID(profiles[i].bookingURL)
                }
            }
        } catch {
            healthyStorage = false
            problem = "Could not load saved configs: " + error.localizedDescription
        }
        selection = profiles.first?.id
    }

    private static func verifyPrivate(_ url: URL, type: FileAttributeType) throws {
        let fields = try FileManager.default.attributesOfItem(atPath: url.path)
        guard fields[.type] as? FileAttributeType == type,
              (fields[.ownerAccountID] as? NSNumber)?.uint32Value == getuid(),
              let mode = fields[.posixPermissions] as? NSNumber, mode.intValue & 0o077 == 0 else {
            throw AppFailure("Saved configs require a private file and directory owned by your account.")
        }
    }

    func persist(_ next: [Profile]) throws {
        guard healthyStorage else { throw AppFailure("Resolve the saved-config error before editing.") }
        let bytes = try JSONEncoder().encode(next)
        try bytes.write(to: file, options: .atomic)
        profiles = next
    }
    func put(_ p: Profile) throws {
        var next = profiles
        if let i = next.firstIndex(where: { $0.id == p.id }) { next[i] = p } else { next.append(p) }
        try persist(next)
    }
    func begin() {
        timer = Timer.scheduledTimer(withTimeInterval: 15, repeats: true) { _ in
            Task { @MainActor in self.tick() }
        }
        if profiles.contains(where: { $0.enabled }) { prepareAlerts() }
    }
    func tick() {
        for p in profiles where p.enabled && (p.mail || alertPermission == .allowed) {
            if Date().timeIntervalSince(p.checked ?? .distantPast) >= Double(p.interval) * 60 { check(p) }
        }
    }
    func refreshNotificationPermission(readStatus: () async -> UNAuthorizationStatus = {
        await UNUserNotificationCenter.current().notificationSettings().authorizationStatus
    }) async {
        guard alertPermission != .requesting else { return }
        permissionRevision += 1
        let revision = permissionRevision
        let status = await readStatus()
        guard revision == permissionRevision else { return }
        switch status {
        case .authorized, .provisional: alertPermission = .allowed
        case .denied:
            alertPermission = .unavailable
            pauseWithoutAlertChannel()
        default: alertPermission = .unknown
        }
    }

    func openNotificationSettings() {
        let pane = URL(string: "x-apple.systempreferences:com.apple.Notifications-Settings.extension")!
        if let id = Bundle.main.bundleIdentifier,
           NSWorkspace.shared.open(pane.appending(queryItems: [URLQueryItem(name: "id", value: id)])) { return }
        if !NSWorkspace.shared.open(pane) {
            problem = "Open System Settings → Notifications → bunny doctor and turn on Allow Notifications."
        }
    }

    private func prepareAlerts() {
        if alertPermission != .requesting {
            permissionRevision += 1
            alertPermission = .requesting
            Task {
                let allowed = await requestPermission()
                alertPermission = allowed ? .allowed : .unavailable
                if !allowed { pauseWithoutAlertChannel() }
                tick()
            }
        }
        tick() // Email can deliver matches while the macOS prompt is open.
    }
    private func pauseWithoutAlertChannel() {
        var next = profiles
        for i in next.indices where next[i].enabled && !next[i].mail {
            next[i].enabled = false
        }
        guard next != profiles else { return }
        do { try persist(next) } catch { problem = error.localizedDescription }
    }
    func saveSettings(_ profile: Profile) throws {
        var p = profile
        if alertPermission == .unavailable && !p.mail { p.enabled = false }
        try put(p)
    }
    func toggle(_ old: Profile) {
        guard !busy.contains(old.id), var p = profiles.first(where: { $0.id == old.id }) else { return }
        p.enabled.toggle()
        if p.enabled { p.campaign = UUID().uuidString; p.checked = nil; p.result = nil; p.ok = nil; p.failures = 0; p.nonConnectionFailures = 0; p.kind = nil }
        do {
            try put(p)
            if p.enabled { prepareAlerts() }
        } catch { problem = error.localizedDescription }
    }
    func check(_ p: Profile) {
        guard !busy.contains(p.id) else { return }
        busy.insert(p.id)
        Task {
            defer { busy.remove(p.id) }
            do {
                let result = try await runCheck(p)
                try finished(p, result)
            } catch {
                do { try finished(p, Reply(ok: false, message: error.localizedDescription, kind: "app")) }
                catch { problem = error.localizedDescription }
            }
        }
    }
    private func finished(_ p: Profile, _ reply: Reply) throws {
        guard var latest = profiles.first(where: { $0.id == p.id }) else { return }
        latest.record(reply)
        try put(latest)
    }
}
