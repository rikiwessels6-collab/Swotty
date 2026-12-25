import Foundation
import UserNotifications

// MARK: - Notifications (reminders and the Focus timer)
enum ReminderScheduler {
    // The hour chosen in Settings (4pm unless changed).
    static var reminderHour: Int {
        guard UserDefaults.standard.object(forKey: "reminderHour") != nil else { return 16 }
        return UserDefaults.standard.integer(forKey: "reminderHour")
    }

    // Turns 16 into "4:00 pm" in the device's own format.
    static func label(forHour hour: Int) -> String {
        let date = Calendar.current.date(bySettingHour: hour, minute: 0, second: 0, of: Date()) ?? Date()
        return date.formatted(date: .omitted, time: .shortened)
    }

    // Assessment, class, review, revision and summary reminders are planned
    // together in NotificationPlan and scheduled by NotificationSync, so
    // they stay within iOS's limit of 64 waiting notifications.

    // ---- Focus timer ----
    // Scheduled on its own, in the slot NotificationPlan keeps free for it.
    static let timerID = "focusTimer"

    static func scheduleTimerEnd(after seconds: TimeInterval, isFocus: Bool) {
        cancelTimer()
        guard seconds > 1 else { return }
        let content = UNMutableNotificationContent()
        content.title = isFocus ? "Focus session done!" : "Break's over"
        content.body = isFocus ? "Nice work. Time for a short break." : "Ready for another focus session?"
        content.sound = .default
        let trigger = UNTimeIntervalNotificationTrigger(timeInterval: seconds, repeats: false)
        add(UNNotificationRequest(identifier: timerID, content: content, trigger: trigger))
    }

    static func cancelTimer() {
        UNUserNotificationCenter.current().removePendingNotificationRequests(withIdentifiers: [timerID])
    }

    // Asks permission the first time, then adds the notification.
    private static func add(_ request: UNNotificationRequest) {
        let center = UNUserNotificationCenter.current()
        center.requestAuthorization(options: [.alert, .sound, .badge]) { granted, _ in
            if granted { center.add(request) }
        }
    }
}
