import Foundation

@main @MainActor struct AlertPermissionTests {
    static func require(_ condition: Bool, _ message: String) throws {
        if !condition { throw AppFailure(message) }
    }

    static func waitFor(_ condition: () -> Bool) async throws {
        for _ in 0..<300 {
            if condition() { return }
            try await Task.sleep(nanoseconds: 10_000_000)
        }
        throw AppFailure("Timed out waiting for a permission or check callback.")
    }

    static func main() async throws {
        umask(0o077)
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        var prompt: CheckedContinuation<Bool, Never>?
        var requests = 0
        var checks: [String] = []
        let store = Store(directory: directory, requestPermission: {
            requests += 1
            return await withCheckedContinuation { prompt = $0 }
        }, runCheck: { profile in
            checks.append(profile.campaign)
            return Reply(ok: true)
        })

        let desktop = Profile()
        var mail = Profile()
        mail.mail = true
        try store.put(desktop)
        try store.put(mail)
        await store.refreshNotificationPermission { .notDetermined }
        try require(store.alertPermission == .unknown && requests == 0,
                    "Reading undecided permission must leave the first prompt available.")
        store.toggle(desktop)
        let firstCampaign = store.profiles[0].campaign
        store.tick()
        try await waitFor { prompt != nil }
        try require(store.alertPermission == .requesting && store.busy.isEmpty && checks.isEmpty,
                    "The pending prompt must leave Pause available and hold desktop-only checks.")

        await store.refreshNotificationPermission { .denied }
        try require(store.alertPermission == .requesting, "Activation interrupted the pending permission prompt.")
        store.toggle(store.profiles[0])
        store.toggle(mail)
        try await waitFor { checks.count == 1 && store.busy.isEmpty }
        try require(requests == 1 && checks == [store.profiles[1].campaign],
                    "An email search must run while the shared prompt is pending.")
        prompt!.resume(returning: true)
        prompt = nil
        try await waitFor { store.alertPermission == .allowed }
        try require(!store.profiles[0].enabled && !checks.contains(firstCampaign),
                    "A late permission grant restarted a paused search.")

        store.toggle(store.profiles[0])
        try await waitFor { prompt != nil }
        prompt!.resume(returning: false)
        prompt = nil
        try await waitFor { store.alertPermission == .unavailable }
        await store.refreshNotificationPermission { .authorized }
        try require(store.alertPermission == .allowed && !store.profiles[0].enabled && requests == 2,
                    "Returning from Settings must recognize a grant without prompting or starting a search.")
        await store.refreshNotificationPermission { .denied }
        try require(store.alertPermission == .unavailable && store.profiles[1].enabled,
                    "Returning from Settings must recognize denial and preserve email monitoring.")
        let restored = Store(directory: directory)
        try require(!restored.profiles[0].enabled && restored.profiles[1].enabled && checks.count == 1,
                    "Denial must pause only searches without email, including on disk.")

        store.toggle(store.profiles[0])
        try await waitFor { prompt != nil }
        store.toggle(store.profiles[0])
        store.toggle(store.profiles[0])
        let newCampaign = store.profiles[0].campaign
        prompt!.resume(returning: true)
        prompt = nil
        try await waitFor { store.profiles[0].ok == true && store.busy.isEmpty }
        store.tick()
        try require(checks == [store.profiles[1].campaign, newCampaign] && requests == 3,
                    "Pause and restart during one prompt must check only the new campaign, once.")
        print("Notification permission tests passed.")
    }
}
