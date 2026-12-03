import SwiftUI
import ServiceManagement
import Sparkle

extension Color {
    static let bloodOrange = Color(nsColor: NSColor(name: nil) { appearance in
        if appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua {
            return NSColor(srgbRed: 1, green: 211.0 / 255, blue: 153.0 / 255, alpha: 1)
        }
        return NSColor(srgbRed: 150.0 / 255, green: 54.0 / 255, blue: 45.0 / 255, alpha: 1)
    })
}

struct SettingsView: View {
    @ObservedObject var store: Store
    let updater: SPUUpdater
    let checkForUpdates: () -> Void
    @State private var canCheckForUpdates = false
    @State private var automaticUpdates = true
    @State private var pending: Profile?
    @State private var login = SMAppService.mainApp.status == .enabled
    private func newConfig() {
        let profile = Profile()
        pending = profile
        store.selection = profile.id
    }

    var body: some View {
        HSplitView {
            VStack(alignment: .leading, spacing: 0) {
                HStack {
                    Text("Configs").font(.subheadline.weight(.semibold)).foregroundStyle(.secondary)
                    Spacer()
                    Button(action: newConfig) { Image(systemName: "plus") }
                        .buttonStyle(.borderless).accessibilityLabel("New config").help("New config")
                }.padding(.horizontal, 14).padding(.top, 12).padding(.bottom, 4)
                List(selection: $store.selection) {
                    ForEach(store.profiles) { profile in
                        Label {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(profile.name).lineLimit(2)
                                Text(profile.enabled && profile.ok == false ? "Last check failed" :
                                        profile.enabled ? "Every \(profile.interval) min" : "Paused")
                                    .font(.caption).foregroundStyle(.secondary)
                            }
                        } icon: {
                            Image(systemName: profile.enabled ? "bell" : "bell.slash")
                        }.tag(profile.id)
                    }
                    if let pending {
                        Label("New config", systemImage: "square.and.pencil").tag(pending.id)
                    }
                }.listStyle(.sidebar)
                Divider()
                VStack(alignment: .leading, spacing: 8) {
                    Toggle("Open at login", isOn: Binding(get: { login }, set: { enabled in
                        do {
                            if enabled { try SMAppService.mainApp.register() }
                            else { try SMAppService.mainApp.unregister() }
                            login = SMAppService.mainApp.status == .enabled
                            if SMAppService.mainApp.status == .requiresApproval { SMAppService.openSystemSettingsLoginItems() }
                        } catch { store.problem = error.localizedDescription }
                    }))
                    Toggle("Automatic Updates", isOn: Binding(get: { automaticUpdates }, set: { enabled in
                        // Sparkle accepts automatic downloads only when checks are enabled.
                        updater.automaticallyChecksForUpdates = enabled
                        updater.automaticallyDownloadsUpdates = enabled
                    }))
                    .onReceive(updater.publisher(for: \.automaticallyChecksForUpdates)
                        .combineLatest(updater.publisher(for: \.automaticallyDownloadsUpdates))) { checks, downloads in
                        automaticUpdates = checks && downloads
                    }
                    Button("Check for Updates…", action: checkForUpdates)
                        .disabled(!canCheckForUpdates)
                        .onReceive(updater.publisher(for: \.canCheckForUpdates)) { canCheckForUpdates = $0 }
                }.toggleStyle(.switch).controlSize(.small).padding(12)
            }.frame(minWidth: 165, idealWidth: 195, maxWidth: 260).background(.regularMaterial)
            if let p = (pending?.id == store.selection ? pending : nil) ?? store.profiles.first(where: { $0.id == store.selection }) {
                Editor(store: store, draft: p, saved: { pending = nil; store.selection = $0 })
                    .id(p.id)
            } else {
                VStack(spacing: 18) {
                    Image(systemName: "calendar.badge.clock").font(.system(size: 52)).foregroundStyle(Color.bloodOrange)
                    Text("Your appointment configs").font(.largeTitle.bold())
                    Text("Save a doctor’s calendar and get an alert when an earlier appointment opens.")
                        .foregroundStyle(.secondary).multilineTextAlignment(.center).frame(maxWidth: 330)
                    Button("Create a config", action: newConfig).buttonStyle(.borderedProminent)
                }.frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }.frame(minWidth: 800, minHeight: 565).tint(.bloodOrange)
        .onChange(of: store.selection) { selected in
            if let pending, selected != pending.id { self.pending = nil }
        }
        .alert("bunny doctor", isPresented: Binding(get:{store.problem != nil}, set:{ if !$0 { store.problem = nil }})) {
            Button("OK") { store.problem = nil }
        } message: { Text(store.problem ?? "") }
    }
}

struct Editor: View {
    @ObservedObject var store: Store
    @State var draft: Profile
    let saved: (UUID) -> Void
    @State private var password = ""
    @State private var feedback = ""
    @State private var working = false
    @State private var picking = false
    @State private var resumeSave: Bool?
    @State private var advanced = false
    @State private var editingCalendar = false
    @State private var showingExample = false
    var live: Profile? { store.profiles.first { $0.id == draft.id } }
    var busy: Bool { working || store.busy.contains(draft.id) }

    func setBookingLink(_ value: String) {
        let link = bookingLinkWithoutPatientID(value)
        if link != draft.bookingURL { draft.availabilityURL = "" }
        draft.bookingURL = link
    }

    func pasteBookingLink() {
        let clipboard = NSPasteboard.general
        let text = clipboard.string(forType: .URL) ?? clipboard.string(forType: .string) ?? ""
        let link = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let url = URLComponents(string: link), url.scheme == "https", url.host == "www.doctolib.de",
              url.user == nil, url.password == nil, url.port == nil else {
            feedback = "Copy the Doctolib dates-page address in your browser, then click Paste."
            return
        }
        setBookingLink(link)
        feedback = "Booking link pasted."
    }

    func date(_ key: WritableKeyPath<Profile, String>) -> Binding<Date> {
        Binding(get: { Day.formatter.date(from: draft[keyPath:key]) ?? Date() },
                set: { draft[keyPath:key] = Day.string($0) })
    }
    func save(testEmail: Bool = false, using resolved: Profile? = nil) {
        working = true; feedback = ""
        var p = resolved ?? draft
        p.name = p.name.trimmingCharacters(in: .whitespacesAndNewlines)
        p.bookingURL = bookingLinkWithoutPatientID(p.bookingURL.trimmingCharacters(in: .whitespacesAndNewlines))
        p.availabilityURL = p.availabilityURL.trimmingCharacters(in: .whitespacesAndNewlines)
        if p.recipient.isEmpty { p.recipient = p.username }
        Task {
            defer { working = false }
            do {
                guard !p.name.isEmpty else { throw AppFailure("Give this config a name.") }
                guard !p.bookingURL.isEmpty else {
                    throw AppFailure("Paste the address from the dates page or click Choose calendar.")
                }
                let checked = try await Engine.run("validate", p)
                if checked.kind == "incomplete" && resolved == nil {
                    resumeSave = testEmail
                    picking = true
                    return
                }
                guard checked.ok else { throw AppFailure(checked.message ?? "Check your calendar settings.") }
                if p.mail {
                    let secret = try password.isEmpty ? Password.read(p) : password
                    if testEmail || !password.isEmpty || live?.mail != true ||
                        p.host != live?.host || p.username != live?.username || p.recipient != live?.recipient || p.port != live?.port {
                        let reply = try await Engine.run("email", p, password: secret)
                        guard reply.ok else { throw AppFailure(reply.message ?? "Email test failed.") }
                    }
                    if !password.isEmpty { try Password.save(secret, for: p) }
                }
                if let live { p.copyMonitoringState(from: live) }
                try store.saveSettings(p); password = ""; draft = p; saved(p.id)
                editingCalendar = false
                feedback = testEmail ? "Test email sent. Settings saved." : "Settings saved."
            } catch { feedback = error.localizedDescription }
        }
    }
    @ViewBuilder private var calendarFields: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Copy the link from your browser").font(.headline)
            Text("1. In the browser where you use Doctolib, open your doctor’s profile and start booking. Choose the location, insurance, patient status and visit reason when asked.")
            Text("2. Stop at the calendar, before choosing a time. Press ⌘L, then ⌘C to copy the full address. Paste the full address below and save. If the address omits the calendar ID, the app will open the dates page to find it.")
        }.fixedSize(horizontal: false, vertical: true)
        LabeledContent("Booking link") {
            TextField("Booking link", text: Binding(get: { draft.bookingURL }, set: setBookingLink),
                      prompt: Text("Paste the dates-page address"))
                .labelsHidden().textFieldStyle(.roundedBorder)
            Button("Paste") { pasteBookingLink() }
        }
        DisclosureGroup("Example with Dr Moreau", isExpanded: $showingExample) {
            VStack(alignment: .leading, spacing: 6) {
                Text("Imagine booking a first consultation with Dr Moreau in Berlin. Once you reach the dates, the address contains /booking/availabilities followed by your selections.")
                Text(verbatim: "https://www.doctolib.de/berlin/example-dr-moreau/booking/availabilities?placeId=practice-123&motiveIds%5B%5D=456&agenda_ids%5B%5D=789")
                    .font(.system(.caption, design: .monospaced))
                Text("Fictional doctor and IDs. Paste the address from your own calendar.")
                    .font(.caption).foregroundStyle(.secondary)
            }.frame(maxWidth: .infinity, alignment: .leading)
             .fixedSize(horizontal: false, vertical: true)
        }
        VStack(alignment: .leading, spacing: 5) {
            Button("Choose calendar…") { resumeSave = nil; picking = true }
            Text("You can also use the app’s separate browser. Make the same booking choices there, then click Use this calendar to fill in the link for you.")
                .font(.callout).foregroundStyle(.secondary)
        }.fixedSize(horizontal: false, vertical: true)
        DisclosureGroup("Calendar request URL (advanced)", isExpanded: $advanced) {
            VStack(alignment: .leading, spacing: 6) {
                Text("Use this if the booking link is missing calendar details. On the same dates page, open your browser’s developer tools, select Network and reload. Find availabilities.json and copy its Request URL, including the query string.")
                    .font(.callout)
                TextField("Request URL", text: $draft.availabilityURL,
                          prompt: Text("Paste only the availabilities.json URL"))
            }.fixedSize(horizontal: false, vertical: true)
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                VStack(alignment: .leading, spacing: 4) {
                    Text(live?.name ?? "New config").font(.title2.weight(.semibold))
                    if live?.enabled == true && live?.mail == false && store.alertPermission == .requesting {
                        Text("Waiting for notification permission. Choose Allow in the macOS prompt, or pause this search.")
                            .font(.callout)
                    } else if live != nil && live?.mail == false && store.alertPermission == .unavailable {
                        Text("Turn on Allow Notifications for bunny doctor, or enable email below.")
                            .font(.callout)
                    }
                    if let last = live?.checked {
                        Text("Last checked \(last.formatted(date: .abbreviated, time: .shortened)) · \(live?.result ?? "")")
                            .font(.caption).foregroundStyle(.secondary).textSelection(.enabled)
                    }
                }; Spacer()
                if let live, !live.enabled && !live.mail && store.alertPermission == .unavailable {
                    Button("Open Notification Settings…") { store.openNotificationSettings() }
                } else if let live {
                    Button(live.enabled ? "Pause" : "Start monitoring") { store.toggle(live) }
                        .disabled(busy || !live.enabled && (draft.hasEdits(comparedTo: live) || !password.isEmpty))
                        .help(live.enabled ? "Pause this search." : "Save edited settings before starting a search.")
                }
            }.padding()
            Divider()
            Form {
                if let live, let guidance = live.failureGuidance {
                    Section("Monitor status") {
                        Text(guidance)
                        if live.canReport {
                            Link("Review report on GitHub…", destination: issueURL(live))
                            Text("The draft includes the last error summary, failure count and app version. Review it before posting publicly.")
                                .font(.caption).foregroundStyle(.secondary)
                        }
                    }
                }
                Section("Doctor") {
                    TextField("Config name", text: $draft.name, prompt: Text("e.g. Family doctor"))
                }
                Section("Booking calendar") {
                    if let live, !live.bookingURL.isEmpty {
                        let summary = live.calendarSummary
                        LabeledContent {
                            if !editingCalendar {
                                Button("Change calendar…") { editingCalendar = true }
                            }
                        } label: {
                            Label {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(summary.provider)
                                    if !summary.details.isEmpty {
                                        Text(summary.details).font(.caption).foregroundStyle(.secondary)
                                    }
                                }
                            } icon: { Image(systemName: "calendar") }
                        }
                        if editingCalendar {
                            Text("Your saved calendar is shown above. Save config applies your changes.")
                                .font(.callout).foregroundStyle(.secondary)
                            calendarFields
                            Button("Cancel calendar changes") {
                                draft.bookingURL = live.bookingURL
                                draft.availabilityURL = live.availabilityURL
                                editingCalendar = false
                            }
                        }
                    } else {
                        calendarFields
                    }
                }
                Section("Appointment window") {
                    Picker("Look for appointments", selection: $draft.fixed) {
                        Text("Rolling window").tag(false); Text("Fixed dates").tag(true)
                    }.pickerStyle(.segmented)
                    if draft.fixed {
                        DatePicker("From", selection: date(\.startDate), displayedComponents: .date)
                        DatePicker("Through", selection: date(\.endDate), displayedComponents: .date)
                    } else { Stepper("Next \(draft.days) days", value: $draft.days, in: 1...730) }
                    Stepper(draft.notice == 0 ? "Earliest · Today" : draft.notice == 1 ? "Earliest · Tomorrow" :
                                "Earliest · In \(draft.notice) days", value: $draft.notice, in: 0...730)
                    LabeledContent("Check frequency") {
                        TextField("Minutes", value: $draft.interval, format: .number.grouping(.never))
                            .labelsHidden().accessibilityLabel("Check frequency in minutes")
                            .frame(width: 55).multilineTextAlignment(.trailing)
                        Text("minutes")
                    }
                    Text("Times follow this Mac · \(TimeZone.current.identifier)").font(.caption).foregroundStyle(.secondary)
                }
                Section("Alerts") {
                    Toggle("Email me as well", isOn: $draft.mail)
                    if draft.mail {
                        TextField("SMTP server", text: $draft.host)
                        TextField("TLS port", value: $draft.port, format: .number.grouping(.never))
                        TextField("Sender account", text: $draft.username)
                        TextField("Recipient", text: $draft.recipient, prompt: Text("Defaults to sender"))
                        SecureField("App password", text: $password, prompt: Text("Saved in your login Keychain"))
                        Link("Create a Gmail app password", destination: URL(string:"https://myaccount.google.com/apppasswords")!)
                        Button("Test email and save") { save(testEmail: true) }
                    }
                }
            }.formStyle(.grouped).disabled(busy)
            Divider()
            HStack {
                Text(busy ? "Working…" : feedback).foregroundStyle(.secondary).font(.callout).textSelection(.enabled)
                Spacer()
                Button("Save config") { save() }.buttonStyle(.borderedProminent).disabled(busy)
            }.padding()
        }.sheet(isPresented: $picking) {
            PickerSheet(initial: bookingLinkWithoutPatientID(draft.bookingURL.trimmingCharacters(in: .whitespacesAndNewlines)),
                        resolving: resumeSave != nil) { booking, request in
                var selection = draft
                selection.bookingURL = bookingLinkWithoutPatientID(booking)
                selection.availabilityURL = request
                draft = selection
                if let testEmail = resumeSave {
                    resumeSave = nil
                    save(testEmail: testEmail, using: selection)
                }
            }
        }
    }
}

func issueURL(_ profile: Profile) -> URL {
    var url = URLComponents(string: "https://github.com/michaelhball/bunny-doctor/issues/new")!
    let categories = ["calendar", "app", "email", "checker"]
    let kind = categories.contains(profile.kind ?? "") ? profile.kind! : "checker"
    // Export only messages we generate. Other errors can include URLs, credentials or local paths.
    let knownMessages = [
        "Doctolib calendar response exceeded the size limit.", "Calendar response is missing its availability list.",
        "Invalid calendar slots.", "Calendar timestamp has no timezone.", "SMTP server rejected the request.",
        "Enable bunny doctor notifications in System Settings or configure email.",
        "Email password unavailable in Keychain. Open this config’s email settings.",
        "The bundled checker could not run."
    ]
    let message = profile.result ?? ""
    let diagnostic: String
    if knownMessages.contains(message) {
        diagnostic = message
    } else if let prefix = message.range(of: #"^(?:Doctolib returned HTTP |HTTP Error )[45][0-9]{2}[.:]"#, options: .regularExpression) {
        let code = message[prefix].dropLast().suffix(3)
        diagnostic = "Calendar request returned HTTP \(code)."
    } else {
        diagnostic = "The \(kind) check failed. Full error details are available locally in Settings."
    }
    let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "unknown"
    let build = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "unknown"
    let body = """
    bunny doctor \(version) (build \(build)), macOS
    Last error: \(diagnostic)
    Category: \(kind)
    Consecutive failed checks: \(profile.failures ?? 0)
    """
    url.queryItems = [URLQueryItem(name: "title", value: "Repeated appointment check failure"),
                      URLQueryItem(name: "body", value: body)]
    return url.url!
}
