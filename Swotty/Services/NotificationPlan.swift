import Foundation

// MARK: - Planning which reminders to schedule
// iOS keeps at most 64 waiting notifications per app and silently drops
// any extra. Swotty can want more than that (a weekly reminder for every
// class plus one for every assessment), so instead of scheduling each one
// on its own, everything is planned here in one place:
//   1. one slot is always kept free for the Focus timer,
//   2. the "notes to review" reminder is always kept,
//   3. the rest are kept soonest first until the limit is reached.
// The plan is redone whenever the data or settings change and whenever
// the app comes back to the front, so reminders that didn't fit move in
// as earlier ones go off.
// Everything here is plain logic with no notification calls, so it can be
// unit tested. NotificationSync does the actual scheduling.
enum NotificationPlan {
    // iOS's limit on waiting notifications for one app.
    static let systemLimit = 64
    // Kept free for the Focus timer, which is scheduled separately.
    static let reservedForFocusTimer = 1
    static var limit: Int { systemLimit - reservedForFocusTimer }

    static let lessonPrefix = "lesson-"
    static let reviewID = "reviewNotes"

    struct Request: Equatable {
        enum Priority: Int, Comparable {
            case always = 0   // kept whatever else is waiting
            case normal = 1   // kept soonest first while there's room

            static func < (a: Priority, b: Priority) -> Bool { a.rawValue < b.rawValue }
        }

        var id: String
        var title: String
        var body: String
        var nextFire: Date            // the next time it goes off
        var dateParts: DateComponents // what the calendar trigger matches
        var repeats: Bool             // weekly class reminders repeat
        var priority: Priority = .normal
    }

    struct Settings: Equatable {
        var reminderHour = 16
        var classRemindersOn = false
        var classMinutesBefore = 10
        var reviewRemindersOn = false
    }

    // ---- Choosing what fits ----

    // Keeps "always" requests first, then the soonest-firing ones, up to `limit`.
    static func choose(_ requests: [Request], limit: Int = NotificationPlan.limit) -> [Request] {
        let ordered = requests.sorted { a, b in
            if a.priority != b.priority { return a.priority < b.priority }
            if a.nextFire != b.nextFire { return a.nextFire < b.nextFire }
            return a.id < b.id   // steady order when two fire at once
        }
        return Array(ordered.prefix(max(0, limit)))
    }

    // Every reminder the user's data asks for, then the ones that fit.
    static func plan(items: [Assessment], subjects: [Subject], lessons: [Lesson],
                     pendingReviewCount: Int, settings: Settings,
                     now: Date, calendar: Calendar = .current,
                     limit: Int = NotificationPlan.limit) -> [Request] {
        func name(_ subjectID: String) -> String? {
            subjects.first { $0.id == subjectID }?.name
        }

        var all: [Request] = []
        for item in items {
            if let request = assessmentRequest(for: item, subjectName: name(item.subjectID) ?? Subject.fallback.name,
                                               hour: settings.reminderHour, now: now, calendar: calendar) {
                all.append(request)
            }
        }
        if settings.classRemindersOn {
            for lesson in lessons {
                if let request = lessonRequest(for: lesson, subjectName: name(lesson.subjectID) ?? "Class",
                                               minutesBefore: settings.classMinutesBefore,
                                               now: now, calendar: calendar) {
                    all.append(request)
                }
            }
        }
        if settings.reviewRemindersOn,
           let request = reviewRequest(pendingCount: pendingReviewCount, hour: settings.reminderHour,
                                       now: now, calendar: calendar) {
            all.append(request)
        }
        return choose(all, limit: limit)
    }

    // ---- One request of each kind ----

    // "Due in N days" reminder at the reminder hour, or nil if there
    // shouldn't be one (none set, done, demo data, or already past).
    static func assessmentRequest(for item: Assessment, subjectName: String, hour: Int,
                                  now: Date, calendar: Calendar = .current) -> Request? {
        guard let daysBefore = item.reminderDaysBefore, !item.isCompleted, !item.isDemo,
              let day = calendar.date(byAdding: .day, value: -daysBefore,
                                      to: calendar.startOfDay(for: item.dueDate)),
              let fireDate = calendar.date(bySettingHour: hour, minute: 0, second: 0, of: day),
              fireDate > now else { return nil }

        return Request(
            id: item.id.uuidString,
            title: "\(subjectName) \(item.type.rawValue.lowercased())",
            body: daysBefore == 1
                ? "\(item.title) is due tomorrow."
                : "\(item.title) is due in \(daysBefore) days.",
            nextFire: fireDate,
            dateParts: calendar.dateComponents([.year, .month, .day, .hour, .minute], from: fireDate),
            repeats: false)
    }

    // Weekly reminder a few minutes before a class.
    static func lessonRequest(for lesson: Lesson, subjectName: String, minutesBefore: Int,
                              now: Date, calendar: Calendar = .current) -> Request? {
        guard let parts = ClassReminders.triggerComponents(for: lesson, minutesBefore: minutesBefore),
              let next = calendar.nextDate(after: now, matching: parts, matchingPolicy: .nextTime)
        else { return nil }

        let start = Lesson.label(forMinutes: lesson.startMinutes)
        return Request(
            id: lessonPrefix + lesson.id.uuidString,
            title: "\(subjectName) in \(minutesBefore) minutes",
            body: lesson.details.isEmpty ? "Starts at \(start)." : "\(start) · \(lesson.details)",
            nextFire: next,
            dateParts: parts,
            repeats: true)
    }

    // "Notes to review" at the next reminder hour, while notes are waiting.
    static func reviewRequest(pendingCount: Int, hour: Int,
                              now: Date, calendar: Calendar = .current) -> Request? {
        guard pendingCount > 0 else { return nil }
        let fireDate = ClassReminders.nextReviewFireDate(after: now, hour: hour, calendar: calendar)
        return Request(
            id: reviewID,
            title: "Notes to review",
            body: pendingCount == 1
                ? "You have 1 note to review."
                : "You have \(pendingCount) notes to review.",
            nextFire: fireDate,
            dateParts: calendar.dateComponents([.year, .month, .day, .hour, .minute], from: fireDate),
            repeats: false,
            priority: .always)
    }
}
