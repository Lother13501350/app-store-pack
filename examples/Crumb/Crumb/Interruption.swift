#if DEBUG
    import UserNotifications

    /// `-notify` on launch: asks for permission to send notifications. A push to this app can then cover another one,
    /// which is how `.github/workflows/e2e.yml` proves that a take stops.
    enum Interruption {
        static func allow() {
            Task {
                do {
                    let allowed = try await UNUserNotificationCenter.current().requestAuthorization(options: [.alert])
                    print("Interruption: \(allowed ? "allowed" : "refused")")
                } catch { print("Interruption: \(error)") }
            }
        }
    }
#endif
