import Foundation
import UserNotifications

// MARK: - Class and review reminders
// 1. A weekly repeating reminder a few minutes before each class.
// 2. A one-off reminder at the user's reminder time when notes are
//    waiting to be reviewed (re-planned every time the notes change).
// Both are off until switched on in Settings.
// They're scheduled together with every other reminder by
// NotificationPlan / NotificationSync, which keep within iOS's limit.
enum ClassReminders {
    static let classEnabledKey = "classRemindersEnabled"
    static let classMinutesKey = "classReminderMinutes"
    static let reviewEnabledKey = "reviewRemindersEnabled"

    static var classRemindersOn: Bool {
        UserDefaults.standard.bool(forKey: classEnabledKey)
    }

    // 10 minutes unless changed in Settings.
    static var minutesBefore: Int {
        guard UserDefaults.standard.object(forKey: classMinutesKey) != nil else { return 10 }
        let saved = UserDefaults.standard.integer(forKey: classMinutesKey)
        return saved > 0 ? saved : 10
    }

    static var reviewRemindersOn: Bool {
        UserDefaults.standard.bool(forKey: reviewEnabledKey)
    }

    // ---- Pure helpers (unit tested) ----

    // When a weekly reminder should fire, or nil if it would fall before midnight.
    static func triggerComponents(for lesson: Lesson, minutesBefore: Int) -> DateComponents? {
        let fireMinutes = lesson.startMinutes - minutesBefore
        guard fireMinutes >= 0 else { return nil }
        var parts = DateComponents()
        parts.weekday = lesson.weekday
        parts.hour = fireMinutes / 60
        parts.minute = fireMinutes % 60
        return parts
    }

    // The next time the review reminder time (e.g. 4pm) comes round.
    static func nextReviewFireDate(after now: Date, hour: Int,
                                   calendar: Calendar = .current) -> Date {
        let today = calendar.date(bySettingHour: hour, minute: 0, second: 0, of: now) ?? now
        if today > now { return today }
        return calendar.date(byAdding: .day, value: 1, to: today) ?? today
    }

    // One reminder due at a specific moment.
    struct UpcomingReminder: Equatable {
        let lesson: Lesson
        let fireDate: Date
    }

    // Reminders for classes in the next `days` days, following Week A / Week B.
    // Used when the timetable alternates, because a weekly repeating
    // notification can't skip every other week. (Unit tested.)
    static func upcomingReminders(lessons: [Lesson], minutesBefore: Int, twoWeek: Bool,
                                  anchor: TimeInterval, weekStart: Int, from now: Date,
                                  days: Int = 14, limit: Int = 50,
                                  calendar: Calendar = .current) -> [UpcomingReminder] {
        var result: [UpcomingReminder] = []
        let startOfToday = calendar.startOfDay(for: now)

        for offset in 0..<days {
            guard let day = calendar.date(byAdding: .day, value: offset, to: startOfToday) else { continue }
            let weekday = calendar.component(.weekday, from: day)
            let weekType: Int? = twoWeek
                ? ScheduleSettings.weekType(for: day, anchor: anchor, weekStart: weekStart, calendar: calendar)
                : nil

            for lesson in lessons where lesson.weekday == weekday && lesson.runs(inWeek: weekType) {
                let fireMinutes = lesson.startMinutes - minutesBefore
                guard fireMinutes >= 0,
                      let fire = calendar.date(bySettingHour: fireMinutes / 60, minute: fireMinutes % 60,
                                               second: 0, of: day),
                      fire > now else { continue }
                result.append(UpcomingReminder(lesson: lesson, fireDate: fire))
            }
        }
        return Array(result.sorted { $0.fireDate < $1.fireDate }.prefix(limit))
    }
}
