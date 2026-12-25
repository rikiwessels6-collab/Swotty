import Foundation
import UserNotifications

// MARK: - Scheduling the planned reminders
// Replaces every waiting reminder (except the Focus timer, which has its
// own slot) with the ones NotificationPlan chose.
enum NotificationSync {
    // Each call gets a number, and only the newest one goes on to add
    // reminders, so two quick changes can't leave a mix of old and new.
    private static var generation = 0

    // Call on the main thread.
    static func apply(_ plan: [NotificationPlan.Request]) {
        generation += 1
        let mine = generation
        let center = UNUserNotificationCenter.current()

        center.getPendingNotificationRequests { pending in
            DispatchQueue.main.async {
                guard mine == generation else { return }
                let old = pending.map(\.identifier).filter { $0 != ReminderScheduler.timerID }
                center.removePendingNotificationRequests(withIdentifiers: old)
                guard !plan.isEmpty else { return }

                // Asks permission the first time; after that it answers straight away.
                center.requestAuthorization(options: [.alert, .sound, .badge]) { granted, _ in
                    guard granted else { return }
                    DispatchQueue.main.async {
                        guard mine == generation else { return }
                        for request in plan {
                            center.add(notificationRequest(for: request))
                        }
                    }
                }
            }
        }
    }

    static func notificationRequest(for request: NotificationPlan.Request) -> UNNotificationRequest {
        let content = UNMutableNotificationContent()
        content.title = request.title
        content.body = request.body
        content.sound = .default
        let trigger = UNCalendarNotificationTrigger(dateMatching: request.dateParts,
                                                    repeats: request.repeats)
        return UNNotificationRequest(identifier: request.id, content: content, trigger: trigger)
    }
}
