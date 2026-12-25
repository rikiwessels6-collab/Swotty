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
    static let dayOfSuffix = "-today"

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
        var twoWeekTimetable = false       // Week A / Week B
        var weekAAnchor: TimeInterval = 0
        var weekStart = 2
        var revisionRemindersOn = false
        var weeklySummaryOn = false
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
        let names: [String: String] = subjects.reduce(into: [:]) { $0[$1.id] = $1.name }

        var all: [Request] = []
        for item in items {
            all += assessmentRequests(for: item, subjectName: names[item.subjectID] ?? Subject.fallback.name,
                                      hour: settings.reminderHour, now: now, calendar: calendar)
        }
        if settings.classRemindersOn {
            all += lessonRequests(lessons: lessons, subjectName: { names[$0] ?? "Class" },
                                  settings: settings, now: now, calendar: calendar)
        }
        if settings.reviewRemindersOn,
           let request = reviewRequest(pendingCount: pendingReviewCount, hour: settings.reminderHour,
                                       now: now, calendar: calendar) {
            all.append(request)
        }
        if settings.revisionRemindersOn {
            let revision = StudyReminders.revisionPlan(items: items.filter { !$0.isDemo },
                                                       subjectName: { names[$0] ?? "Your" },
                                                       hour: settings.reminderHour,
                                                       now: now, calendar: calendar)
            all += revision.map { request(from: $0, calendar: calendar) }
        }
        if settings.weeklySummaryOn,
           let summary = StudyReminders.weeklySummary(items: items.filter { !$0.isDemo },
                                                      now: now, calendar: calendar) {
            all.append(request(from: summary, calendar: calendar))
        }
        return choose(all, limit: limit)
    }

    // ---- One request of each kind ----

    // "Due in N days" at the reminder hour, plus a second nudge on the day
    // it's due. Empty if there shouldn't be any (none set, done, demo data,
    // or already past).
    static func assessmentRequests(for item: Assessment, subjectName: String, hour: Int,
                                   now: Date, calendar: Calendar = .current) -> [Request] {
        guard let daysBefore = item.reminderDaysBefore, !item.isCompleted, !item.isDemo else { return [] }
        let title = "\(subjectName) \(item.type.rawValue.lowercased())"

        func at(daysBefore: Int, id: String, body: String) -> Request? {
            guard let day = calendar.date(byAdding: .day, value: -daysBefore,
                                          to: calendar.startOfDay(for: item.dueDate)),
                  let fireDate = calendar.date(bySettingHour: hour, minute: 0, second: 0, of: day),
                  fireDate > now else { return nil }
            return Request(id: id, title: title, body: body, nextFire: fireDate,
                           dateParts: calendar.dateComponents([.year, .month, .day, .hour, .minute], from: fireDate),
                           repeats: false)
        }

        var result: [Request] = []
        let early = daysBefore == 1
            ? "\(item.title) is due tomorrow."
            : "\(item.title) is due in \(daysBefore) days."
        if let request = at(daysBefore: daysBefore, id: item.id.uuidString,
                            body: daysBefore == 0 ? "\(item.title) is due today." : early) {
            result.append(request)
        }
        if daysBefore > 0,
           let request = at(daysBefore: 0, id: item.id.uuidString + dayOfSuffix,
                            body: "\(item.title) is due today.") {
            result.append(request)
        }
        return result
    }

    // Class reminders. Same every week: one weekly repeating reminder per
    // lesson. Week A / Week B: dated reminders for the next two weeks,
    // because a repeating one can't skip alternate weeks (topped up each
    // time the plan is redone).
    static func lessonRequests(lessons: [Lesson], subjectName: (String) -> String,
                               settings: Settings, now: Date,
                               calendar: Calendar = .current) -> [Request] {
        let minutes = settings.classMinutesBefore
        if settings.twoWeekTimetable {
            let upcoming = ClassReminders.upcomingReminders(
                lessons: lessons, minutesBefore: minutes, twoWeek: true,
                anchor: settings.weekAAnchor, weekStart: settings.weekStart,
                from: now, limit: Int.max, calendar: calendar)
            return upcoming.map { item in
                let text = lessonText(item.lesson, subjectName: subjectName(item.lesson.subjectID), minutes: minutes)
                return Request(
                    id: "\(lessonPrefix)\(item.lesson.id.uuidString)-\(Int(item.fireDate.timeIntervalSince1970))",
                    title: text.title, body: text.body, nextFire: item.fireDate,
                    dateParts: calendar.dateComponents([.year, .month, .day, .hour, .minute], from: item.fireDate),
                    repeats: false)
            }
        }
        return lessons.compactMap {
            lessonRequest(for: $0, subjectName: subjectName($0.subjectID), minutesBefore: minutes,
                          now: now, calendar: calendar)
        }
    }

    // Weekly reminder a few minutes before a class.
    static func lessonRequest(for lesson: Lesson, subjectName: String, minutesBefore: Int,
                              now: Date, calendar: Calendar = .current) -> Request? {
        guard let parts = ClassReminders.triggerComponents(for: lesson, minutesBefore: minutesBefore),
              let next = calendar.nextDate(after: now, matching: parts, matchingPolicy: .nextTime)
        else { return nil }

        let text = lessonText(lesson, subjectName: subjectName, minutes: minutesBefore)
        return Request(
            id: lessonPrefix + lesson.id.uuidString,
            title: text.title,
            body: text.body,
            nextFire: next,
            dateParts: parts,
            repeats: true)
    }

    private static func lessonText(_ lesson: Lesson, subjectName: String,
                                   minutes: Int) -> (title: String, body: String) {
        let start = Lesson.label(forMinutes: lesson.startMinutes)
        return ("\(subjectName) in \(minutes) minutes",
                lesson.details.isEmpty ? "Starts at \(start)." : "\(start) · \(lesson.details)")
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

    // A revision nudge or the Sunday summary, planned by StudyReminders.
    static func request(from planned: PlannedNotification, calendar: Calendar = .current) -> Request {
        Request(id: planned.id, title: planned.title, body: planned.body, nextFire: planned.fireDate,
                dateParts: calendar.dateComponents([.year, .month, .day, .hour, .minute], from: planned.fireDate),
                repeats: false)
    }
}
