#if DEBUG
    import UserNotifications

    /// `-notify` on launch: asks for permission, then shows a banner every few seconds. It is here to prove that a
    /// take stops when a notification covers the app. There are several because a simulator sometimes drops the first.
    final class Interruption: NSObject, UNUserNotificationCenterDelegate, Sendable {
        static let shared = Interruption()

        func schedule() {
            let center = UNUserNotificationCenter.current()
            center.delegate = self
            Task {
                do {
                    guard try await center.requestAuthorization(options: [.alert]) else {
                        return print("Interruption: not allowed to notify")
                    }
                    for number in 1...6 {
                        let content = UNMutableNotificationContent()
                        content.title = "Interruption \(number)"
                        content.body = "This covers the app."
                        let trigger = UNTimeIntervalNotificationTrigger(
                            timeInterval: Double(number) * 5, repeats: false)
                        try await center.add(
                            UNNotificationRequest(identifier: "test-\(number)", content: content, trigger: trigger))
                    }
                } catch { print("Interruption: \(error)") }
            }
        }

        func userNotificationCenter(
            _ center: UNUserNotificationCenter, willPresent notification: UNNotification
        ) async -> UNNotificationPresentationOptions { [.banner] }
    }
#endif
