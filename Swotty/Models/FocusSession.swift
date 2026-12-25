import Foundation

// MARK: - Focus timer state
// Everything the Focus timer needs to carry on after iOS closes the app.
// It is saved whenever it changes, so a session that was running when
// the app was closed can be picked up again, and a focus block that
// finished while the app was closed still adds its minutes to the task.
struct FocusSession: Codable, Equatable {
    var isBreak = false
    var endDate: Date? = nil                 // set while running
    var pausedRemaining: TimeInterval? = nil // set while paused
    var phaseMinutes = 25                    // length of the current block when it started
    var linkedItemID: UUID? = nil            // the task finished focus time goes to

    // Not saved: it starts from zero each time the app opens, as before.
    var sessionsDone = 0

    enum CodingKeys: String, CodingKey {
        case isBreak, endDate, pausedRemaining, phaseMinutes, linkedItemID
    }

    // Study time earned by a finished focus block.
    struct Credit: Equatable {
        let itemID: UUID?
        let minutes: Int
    }

    var isRunning: Bool { endDate != nil }
    var isIdle: Bool { endDate == nil && pausedRemaining == nil }

    // Time left in the current block. When idle, a full block of `idleLength`.
    func remaining(at now: Date, idleLength: TimeInterval) -> TimeInterval {
        if let endDate { return max(0, endDate.timeIntervalSince(now)) }
        if let pausedRemaining { return pausedRemaining }
        return idleLength
    }

    // Starts a new block, or resumes a paused one.
    // Returns how many seconds are left, for the end-of-timer notification.
    @discardableResult
    mutating func start(focusMinutes: Int, breakMinutes: Int, now: Date) -> TimeInterval {
        let length: TimeInterval
        if let pausedRemaining {
            length = pausedRemaining
        } else {
            phaseMinutes = isBreak ? breakMinutes : focusMinutes
            length = Double(phaseMinutes) * 60
        }
        endDate = now.addingTimeInterval(length)
        pausedRemaining = nil
        return length
    }

    mutating func pause(now: Date) {
        guard let endDate else { return }
        pausedRemaining = max(0, endDate.timeIntervalSince(now))
        self.endDate = nil
    }

    mutating func reset() {
        endDate = nil
        pausedRemaining = nil
    }

    // Ends the current block and moves to the next one (focus ↔ break).
    // A focus block that ran to the end earns its minutes.
    mutating func finish(countTime: Bool) -> Credit? {
        var credit: Credit? = nil
        if countTime && !isBreak {
            sessionsDone += 1
            credit = Credit(itemID: linkedItemID, minutes: phaseMinutes)
        }
        reset()
        isBreak.toggle()
        return credit
    }

    // If a running block has reached its end (for example while the app
    // was closed), finishes it. Returns the credit for a finished focus
    // block. Calling it again returns nil, so minutes are only added once.
    mutating func finishIfDue(at now: Date) -> Credit? {
        guard let endDate, now >= endDate else { return nil }
        return finish(countTime: true)
    }
}
