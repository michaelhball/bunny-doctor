import SwiftUI
import ServiceManagement

struct SettingsView: View {
    @ObservedObject var store: Store
    @State private var pending: Profile?
    @State private var login = SMAppService.mainApp.status == .enabled
    var body: some View {
        HStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 12) {
                Label("Appointment Watch", systemImage: "calendar.badge.clock")
                    .font(.headline).foregroundStyle(.teal).padding(.top, 10)
                HStack { Text("Configs").font(.title2.bold()); Spacer()
                    Button { pending = Profile(); store.selection = nil } label: { Image(systemName: "plus") }
                        .help("New config")
                }
                ScrollView {
                    VStack(spacing: 4) {
                        ForEach(store.profiles) { p in
                            Button {
                                pending = nil; store.selection = p.id
                            } label: {
                                HStack {
                                    Image(systemName: p.enabled ? "bell.fill" : "bell.slash")
                                        .foregroundStyle(!p.enabled ? Color.secondary : p.ok == false ? Color.red : p.ok == true ? Color.green : Color.teal)
                                    VStack(alignment: .leading) {
                                        Text(p.name).lineLimit(2).fontWeight(.medium)
                                        Text(p.enabled && p.ok == false ? "Last check failed" : p.enabled ? "Every \(p.interval) min" : "Paused")
                                            .font(.caption).foregroundStyle(.secondary)
                                    }; Spacer()
                                }.padding(9).contentShape(Rectangle())
                            }.buttonStyle(.plain).background(store.selection == p.id ? Color.teal.opacity(0.13) : .clear,
                                                            in: RoundedRectangle(cornerRadius: 8))
                        }
                    }
                }
                Toggle("Open at login", isOn: Binding(get: { login }, set: { enabled in
                    do {
                        if enabled { try SMAppService.mainApp.register() }
                        else { try SMAppService.mainApp.unregister() }
                        login = SMAppService.mainApp.status == .enabled
                        if SMAppService.mainApp.status == .requiresApproval { SMAppService.openSystemSettingsLoginItems() }
                    } catch { store.problem = error.localizedDescription }
                })).toggleStyle(.switch).controlSize(.small)
            }.padding(16).frame(width: 215).background(.regularMaterial)
            Divider()
            if let p = pending ?? store.profiles.first(where: { $0.id == store.selection }) {
                Editor(store: store, draft: p, saved: { pending = nil; store.selection = $0 })
                    .id(p.id)
            } else {
                VStack(spacing: 18) {
                    Image(systemName: "calendar.badge.clock").font(.system(size: 52)).foregroundStyle(.teal)
                    Text("Your appointment configs").font(.largeTitle.bold())
                    Text("Save a doctor’s calendar and get an alert when an earlier appointment opens.")
                        .foregroundStyle(.secondary).multilineTextAlignment(.center).frame(maxWidth: 330)
                    Button("Create a config") { pending = Profile() }.buttonStyle(.borderedProminent)
                }.frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }.frame(minWidth: 800, minHeight: 565).tint(.teal)
        .alert("Appointment Watch", isPresented: Binding(get:{store.problem != nil}, set:{ if !$0 { store.problem = nil }})) {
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
    @State private var advanced = false
    var live: Profile? { store.profiles.first { $0.id == draft.id } }
    var busy: Bool { working || store.busy.contains(draft.id) }

    func date(_ key: WritableKeyPath<Profile, String>) -> Binding<Date> {
        Binding(get: { Day.formatter.date(from: draft[keyPath:key]) ?? Date() },
                set: { draft[keyPath:key] = Day.string($0) })
    }
    func save(testEmail: Bool = false) {
        working = true; feedback = ""
        var p = draft
        p.name = p.name.trimmingCharacters(in: .whitespacesAndNewlines)
        p.bookingURL = p.bookingURL.trimmingCharacters(in: .whitespacesAndNewlines)
        p.availabilityURL = p.availabilityURL.trimmingCharacters(in: .whitespacesAndNewlines)
        if p.recipient.isEmpty { p.recipient = p.username }
        Task {
            defer { working = false }
            do {
                guard !p.name.isEmpty else { throw AppFailure("Give this config a name.") }
                let checked = try await Engine.run("validate", p)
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
                feedback = testEmail ? "Test email sent. Settings saved." : "Settings saved."
            } catch { feedback = error.localizedDescription }
        }
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                VStack(alignment: .leading, spacing: 4) {
                    Text(live?.name ?? "New config").font(.title.bold())
                    if live?.enabled == true && live?.mail == false && store.alertPermission == .requesting {
                        Text("Waiting for notification permission. Choose Allow in the macOS prompt, or pause this search.")
                            .font(.callout)
                    } else if live != nil && live?.mail == false && store.alertPermission == .unavailable {
                        Text("To start monitoring, allow notifications in System Settings or enable email below.")
                            .font(.callout)
                    }
                    if let last = live?.checked {
                        Text("Last checked \(last.formatted(date: .abbreviated, time: .shortened)) · \(live?.result ?? "")")
                            .font(.caption).foregroundStyle(.secondary).textSelection(.enabled)
                    }
                }; Spacer()
                if let live {
                    Button(live.enabled ? "Pause" : "Start monitoring") { store.toggle(live) }
                        .disabled(busy || !live.enabled && (draft.hasEdits(comparedTo: live) || !password.isEmpty))
                        .help(live.enabled ? "Pause this search." : "Save edited settings before starting a search.")
                }
            }.padding()
            Divider()
            Form {
                if let live, live.enabled, live.ok == false, (live.failures ?? 0) >= 2 {
                    Section("Monitor status") {
                        Text("\(live.failures ?? 0) consecutive checks failed.")
                        if !live.canReport {
                            Text("Check your internet connection. The next check is scheduled automatically.")
                        } else {
                            Link("Review an issue draft on GitHub…", destination: issueURL(live))
                        }
                    }
                }
                Section("Doctor") {
                    TextField("Config name", text: $draft.name, prompt: Text("e.g. Family doctor"))
                    LabeledContent("Doctolib calendar") {
                        Button("Choose calendar…") { picking = true }
                    }
                    TextField("Booking link", text: Binding(get: {draft.bookingURL}, set: {
                        draft.bookingURL = $0; draft.availabilityURL = ""
                    }), prompt: Text("Paste the link from the available dates page"))
                    DisclosureGroup("Calendar request URL", isExpanded: $advanced) {
                        TextField("Availability URL", text: $draft.availabilityURL)
                        Text("Use the public availabilities.json URL if the booking link has no agenda ID.")
                            .font(.caption).foregroundStyle(.secondary)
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
            PickerSheet(initial: draft.bookingURL) { booking, request in
                draft.bookingURL = booking; draft.availabilityURL = request
            }
        }
    }
}

func issueURL(_ profile: Profile) -> URL {
    var url = URLComponents(string: "https://github.com/michaelhball/migs-doctolib/issues/new")!
    let categories = ["calendar", "app", "email", "checker"]
    let kind = categories.contains(profile.kind ?? "") ? profile.kind! : "checker"
    let body = "macOS menu bar app. Consecutive failed checks: \(profile.failures ?? 0). Category: \(kind)."
    url.queryItems = [URLQueryItem(name: "title", value: "Repeated appointment check failure"),
                      URLQueryItem(name: "body", value: body)]
    return url.url!
}
