import XCTest
@testable import Swotty

final class NotificationPlanTests: XCTestCase {
    private var calendar: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "Australia/Brisbane")!
        return c
    }()

    // Monday 7 December 2026, 9:00 am Brisbane time.
    private var monday9am: Date {
        calendar.date(from: DateComponents(year: 2026, month: 12, day: 7, hour: 9))!
    }

    private func day(_ offset: Int) -> Date {
        calendar.date(byAdding: .day, value: offset, to: monday9am)!
    }

    private func request(_ id: String, at date: Date,
                         priority: NotificationPlan.Request.Priority = .normal) -> NotificationPlan.Request {
        NotificationPlan.Request(id: id, title: id, body: "", nextFire: date,
                                 dateParts: DateComponents(), repeats: false, priority: priority)
    }

    private func assessment(dueIn days: Int, remindDaysBefore: Int? = 1) -> Assessment {
        var item = Assessment(title: "Test", type: .exam, subjectID: Subject.maths.id, dueDate: day(days))
        item.reminderDaysBefore = remindDaysBefore
        return item
    }

    // ---- Choosing ----

    func testLimitLeavesASlotForTheFocusTimer() {
        XCTAssertEqual(NotificationPlan.limit, 63)
    }

    func testKeepsEverythingWhenUnderTheLimit() {
        let all = (0..<10).map { request("r\($0)", at: day($0)) }
        XCTAssertEqual(NotificationPlan.choose(all).count, 10)
    }

    func testKeepsTheSoonestWhenOverTheLimit() {
        let all = (0..<100).reversed().map { request("r\($0)", at: day($0)) }
        let kept = NotificationPlan.choose(all)
        XCTAssertEqual(kept.count, 63)
        XCTAssertEqual(kept.first?.id, "r0")
        XCTAssertEqual(kept.last?.id, "r62")
    }

    func testReviewReminderIsAlwaysKept() {
        var all = (0..<100).map { request("r\($0)", at: day($0)) }
        all.append(request(NotificationPlan.reviewID, at: day(200), priority: .always))
        let kept = NotificationPlan.choose(all)
        XCTAssertEqual(kept.count, 63)
        XCTAssertTrue(kept.contains { $0.id == NotificationPlan.reviewID })
        XCTAssertFalse(kept.contains { $0.id == "r62" }, "Something else made room for it")
    }

    // ---- Building the whole plan ----

    func testFullTimetableAndAssessmentsStayUnderTheLimit() {
        // Six lessons a day, Monday to Friday: 30 weekly reminders.
        var lessons: [Lesson] = []
        for weekday in 2...6 {
            for slot in 0..<6 {
                let start = 8 * 60 + 30 + slot * 55
                lessons.append(Lesson(subjectID: Subject.maths.id, weekday: weekday,
                                      startMinutes: start, endMinutes: start + 50))
            }
        }
        // 50 assessments due over the coming weeks.
        let items = (2..<52).map { assessment(dueIn: $0) }
        let settings = NotificationPlan.Settings(reminderHour: 16, classRemindersOn: true,
                                                 classMinutesBefore: 10, reviewRemindersOn: true)

        let plan = NotificationPlan.plan(items: items, subjects: Subject.defaults, lessons: lessons,
                                         pendingReviewCount: 2, settings: settings,
                                         now: monday9am, calendar: calendar)

        XCTAssertEqual(plan.count, 63)
        XCTAssertTrue(plan.contains { $0.id == NotificationPlan.reviewID })
        // Every class this week comes before an assessment reminder weeks away.
        XCTAssertEqual(plan.filter { $0.id.hasPrefix(NotificationPlan.lessonPrefix) }.count, 30)
        // The assessments kept are the soonest ones.
        let soonest = items.first!
        let latest = items.last!
        XCTAssertTrue(plan.contains { $0.id == soonest.id.uuidString })
        XCTAssertFalse(plan.contains { $0.id == latest.id.uuidString })
    }

    func testClassAndReviewRemindersOnlyWhenSwitchedOn() {
        let lesson = Lesson(subjectID: Subject.maths.id, weekday: 3, startMinutes: 540, endMinutes: 585)
        let plan = NotificationPlan.plan(items: [], subjects: Subject.defaults, lessons: [lesson],
                                         pendingReviewCount: 3, settings: .init(),
                                         now: monday9am, calendar: calendar)
        XCTAssertTrue(plan.isEmpty)
    }

    // ---- Single reminders ----

    func testAssessmentReminderTime() throws {
        let item = assessment(dueIn: 3, remindDaysBefore: 2)
        let request = try XCTUnwrap(NotificationPlan.assessmentRequest(
            for: item, subjectName: "Maths", hour: 16, now: monday9am, calendar: calendar))
        // Due Thursday, two days before → Tuesday at 4 pm.
        XCTAssertEqual(request.nextFire, calendar.date(from: DateComponents(year: 2026, month: 12, day: 8, hour: 16)))
        XCTAssertEqual(request.dateParts.day, 8)
        XCTAssertEqual(request.dateParts.hour, 16)
        XCTAssertFalse(request.repeats)
        XCTAssertEqual(request.body, "Test is due in 2 days.")
    }

    func testNoAssessmentReminderWhenNotWanted() {
        func make(_ change: (inout Assessment) -> Void) -> NotificationPlan.Request? {
            var item = assessment(dueIn: 5)
            change(&item)
            return NotificationPlan.assessmentRequest(for: item, subjectName: "Maths", hour: 16,
                                                      now: monday9am, calendar: calendar)
        }
        XCTAssertNotNil(make { _ in })
        XCTAssertNil(make { $0.reminderDaysBefore = nil })
        XCTAssertNil(make { $0.isCompleted = true })
        XCTAssertNil(make { $0.isDemo = true })
        XCTAssertNil(make { $0.dueDate = self.day(-1) }, "Already past")
    }

    func testLessonReminderNextFireIsLaterThisWeek() throws {
        // Wednesday 9:00 class, 10 minutes before → Wednesday 8:50.
        let lesson = Lesson(subjectID: Subject.maths.id, weekday: 4, startMinutes: 540, endMinutes: 585)
        let request = try XCTUnwrap(NotificationPlan.lessonRequest(
            for: lesson, subjectName: "Maths", minutesBefore: 10, now: monday9am, calendar: calendar))
        XCTAssertEqual(request.nextFire,
                       calendar.date(from: DateComponents(year: 2026, month: 12, day: 9, hour: 8, minute: 50)))
        XCTAssertTrue(request.repeats)
        XCTAssertEqual(request.dateParts.weekday, 4)
        XCTAssertEqual(request.id, NotificationPlan.lessonPrefix + lesson.id.uuidString)
    }

    func testLessonReminderThatHasPassedTodayMovesToNextWeek() throws {
        // Monday 8:30 class, reminder 8:20, and it's already 9:00 on Monday.
        let lesson = Lesson(subjectID: Subject.maths.id, weekday: 2, startMinutes: 510, endMinutes: 560)
        let request = try XCTUnwrap(NotificationPlan.lessonRequest(
            for: lesson, subjectName: "Maths", minutesBefore: 10, now: monday9am, calendar: calendar))
        XCTAssertEqual(request.nextFire,
                       calendar.date(from: DateComponents(year: 2026, month: 12, day: 14, hour: 8, minute: 20)))
    }

    func testReviewReminder() throws {
        XCTAssertNil(NotificationPlan.reviewRequest(pendingCount: 0, hour: 16, now: monday9am, calendar: calendar))
        let request = try XCTUnwrap(NotificationPlan.reviewRequest(pendingCount: 1, hour: 16,
                                                                   now: monday9am, calendar: calendar))
        XCTAssertEqual(request.priority, .always)
        XCTAssertEqual(request.body, "You have 1 note to review.")
    }
}
