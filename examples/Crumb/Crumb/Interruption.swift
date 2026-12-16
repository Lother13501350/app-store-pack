#if DEBUG
    import UserNotifications

    /// `-notify` on launch: asks for permission, then shows a banner a few seconds later. It is here to prove that a
    /// take stops when a notification covers the app.
    final class Interruption: NSObject, UNUserNotificationCenterDelegate, Sendable {
        static let shared = Interruption()

        func schedule() {
            let center = UNUserNotificationCenter.current()
            center.delegate = self
            Task {
                guard (try? await center.requestAuthorization(options: [.alert])) == true else { return }
                let content = UNMutableNotificationContent()
                content.title = "Interruption"
                content.body = "This covers the app."
                let trigger = UNTimeIntervalNotificationTrigger(timeInterval: 4, repeats: false)
                try? await center.add(UNNotificationRequest(identifier: "test", content: content, trigger: trigger))
            }
        }

        func userNotificationCenter(
            _ center: UNUserNotificationCenter, willPresent notification: UNNotification
        ) async -> UNNotificationPresentationOptions { [.banner] }
    }
#endif
