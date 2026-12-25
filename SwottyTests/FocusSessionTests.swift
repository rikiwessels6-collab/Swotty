import XCTest
@testable import Swotty

final class FocusSessionTests: XCTestCase {
    private let start = Date(timeIntervalSince1970: 1_800_000_000)
    private let taskID = UUID()

    private func runningFocus() -> FocusSession {
        var session = FocusSession()
        session.linkedItemID = taskID
        session.start(focusMinutes: 25, breakMinutes: 5, now: start)
        return session
    }

    func testStartSetsEndDateFromFocusLength() {
        let session = runningFocus()
        XCTAssertEqual(session.endDate, start.addingTimeInterval(25 * 60))
        XCTAssertEqual(session.phaseMinutes, 25)
        XCTAssertTrue(session.isRunning)
    }

    func testPauseAndResumeKeepsTheTimeLeft() {
        var session = runningFocus()
        session.pause(now: start.addingTimeInterval(10 * 60))
        XCTAssertEqual(session.pausedRemaining, 15 * 60)
        XCTAssertFalse(session.isRunning)
        XCTAssertFalse(session.isIdle)

        // An hour later the paused block still has 15 minutes left.
        let later = start.addingTimeInterval(70 * 60)
        XCTAssertEqual(session.remaining(at: later, idleLength: 0), 15 * 60)
        XCTAssertNil(session.finishIfDue(at: later))

        let left = session.start(focusMinutes: 25, breakMinutes: 5, now: later)
        XCTAssertEqual(left, 15 * 60)
        XCTAssertEqual(session.endDate, later.addingTimeInterval(15 * 60))
        XCTAssertEqual(session.phaseMinutes, 25, "Resuming keeps the block's length for the credit")
    }

    func testNothingHappensBeforeTheEnd() {
        var session = runningFocus()
        XCTAssertNil(session.finishIfDue(at: start.addingTimeInterval(24 * 60)))
        XCTAssertTrue(session.isRunning)
    }

    func testFocusBlockThatEndedWhileClosedIsCreditedOnce() {
        var session = runningFocus()
        let backLater = start.addingTimeInterval(3 * 60 * 60)

        let credit = session.finishIfDue(at: backLater)
        XCTAssertEqual(credit, FocusSession.Credit(itemID: taskID, minutes: 25))
        XCTAssertTrue(session.isBreak)
        XCTAssertTrue(session.isIdle, "The break waits to be started")
        XCTAssertEqual(session.sessionsDone, 1)

        XCTAssertNil(session.finishIfDue(at: backLater), "Minutes are only added once")
    }

    func testBreakEndingEarnsNothing() {
        var session = runningFocus()
        _ = session.finishIfDue(at: start.addingTimeInterval(25 * 60))
        session.start(focusMinutes: 25, breakMinutes: 5, now: start.addingTimeInterval(30 * 60))
        XCTAssertEqual(session.phaseMinutes, 5)

        XCTAssertNil(session.finishIfDue(at: start.addingTimeInterval(40 * 60)))
        XCTAssertFalse(session.isBreak)
        XCTAssertTrue(session.isIdle)
    }

    func testSkipEarnsNothing() {
        var session = runningFocus()
        XCTAssertNil(session.finish(countTime: false))
        XCTAssertTrue(session.isBreak)
        XCTAssertEqual(session.sessionsDone, 0)
    }

    func testSavedSessionComesBackTheSame() throws {
        var session = runningFocus()
        session.sessionsDone = 3
        let data = try JSONEncoder().encode(session)
        let restored = try JSONDecoder().decode(FocusSession.self, from: data)

        XCTAssertEqual(restored.endDate, session.endDate)
        XCTAssertEqual(restored.linkedItemID, taskID)
        XCTAssertEqual(restored.phaseMinutes, 25)
        XCTAssertEqual(restored.isBreak, false)
        XCTAssertEqual(restored.sessionsDone, 0, "The session count isn't saved")
    }

    func testTimerFinishesASavedBlockWhenTheAppOpens() throws {
        let suite = "FocusSessionTests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }

        // A focus block that started an hour ago and was never finished,
        // as if iOS closed the app part way through.
        var saved = FocusSession()
        saved.linkedItemID = taskID
        saved.start(focusMinutes: 25, breakMinutes: 5, now: Date().addingTimeInterval(-60 * 60))
        defaults.set(try JSONEncoder().encode(saved), forKey: FocusTimer.storageKey)

        let timer = FocusTimer(store: nil, defaults: defaults)
        XCTAssertTrue(timer.isBreak)
        XCTAssertTrue(timer.isIdle)
        XCTAssertEqual(timer.sessionsDone, 1)
        XCTAssertEqual(timer.linkedItemID, taskID)

        // The finished state was saved, so opening again doesn't credit twice.
        let again = try XCTUnwrap(FocusTimer.load(from: defaults))
        XCTAssertTrue(again.isBreak)
        XCTAssertNil(again.endDate)
    }

    func testTimerKeepsARunningBlockGoing() throws {
        let suite = "FocusSessionTests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }

        var saved = FocusSession()
        saved.start(focusMinutes: 25, breakMinutes: 5, now: Date().addingTimeInterval(-5 * 60))
        defaults.set(try JSONEncoder().encode(saved), forKey: FocusTimer.storageKey)

        let timer = FocusTimer(store: nil, defaults: defaults)
        XCTAssertTrue(timer.isRunning)
        XCTAssertFalse(timer.isBreak)
        XCTAssertEqual(timer.session.endDate, saved.endDate)
    }
}
