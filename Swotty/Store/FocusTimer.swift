import SwiftUI

// MARK: - Focus timer (lives for the whole app, not just the Focus tab)
// Keeps the timer going when the user switches tabs, saves it so it
// survives iOS closing the app, and adds finished focus time to the
// linked task even if the block ended while the app was closed.
final class FocusTimer: ObservableObject {
    static let storageKey = "focusTimer.session"

    @Published private(set) var session: FocusSession {
        didSet { save() }
    }

    private weak var store: StudyStore?
    private let defaults: UserDefaults
    private var endTimer: Timer?

    init(store: StudyStore?, defaults: UserDefaults = .standard) {
        self.store = store
        self.defaults = defaults
        session = FocusTimer.load(from: defaults) ?? FocusSession()
        catchUp()
        save()
    }

    var isRunning: Bool { session.isRunning }
    var isIdle: Bool { session.isIdle }
    var isBreak: Bool { session.isBreak }
    var sessionsDone: Int { session.sessionsDone }

    var linkedItemID: UUID? {
        get { session.linkedItemID }
        set { session.linkedItemID = newValue }
    }

    // ---- Controls ----
    func start(focusMinutes: Int, breakMinutes: Int, now: Date = Date()) {
        let length = session.start(focusMinutes: focusMinutes, breakMinutes: breakMinutes, now: now)
        ReminderScheduler.scheduleTimerEnd(after: length, isFocus: !session.isBreak)
        scheduleEndTimer()
    }

    func pause(now: Date = Date()) {
        session.pause(now: now)
        ReminderScheduler.cancelTimer()
        scheduleEndTimer()
    }

    func reset() {
        session.reset()
        ReminderScheduler.cancelTimer()
        scheduleEndTimer()
    }

    func skip() {
        _ = session.finish(countTime: false)
        ReminderScheduler.cancelTimer()
        scheduleEndTimer()
    }

    // Finishes a block whose time is up. Called when the app opens or comes
    // back to the front, when the in-app timer fires, and by the clock tick.
    func catchUp(now: Date = Date()) {
        if let credit = session.finishIfDue(at: now) {
            // The end-of-timer notification has already gone off by now;
            // this just clears it if it hasn't.
            ReminderScheduler.cancelTimer()
            if let id = credit.itemID {
                store?.addStudyMinutes(credit.minutes, to: id)
            }
        }
        scheduleEndTimer()
    }

    // ---- In-app timer ----
    // Fires at the end of a running block while the app is open.
    private func scheduleEndTimer() {
        endTimer?.invalidate()
        endTimer = nil
        guard let endDate = session.endDate else { return }
        let timer = Timer(fire: endDate, interval: 0, repeats: false) { [weak self] _ in
            self?.catchUp()
        }
        RunLoop.main.add(timer, forMode: .common)
        endTimer = timer
    }

    // ---- Saving ----
    private func save() {
        if let data = try? JSONEncoder().encode(session) {
            defaults.set(data, forKey: FocusTimer.storageKey)
        }
    }

    static func load(from defaults: UserDefaults) -> FocusSession? {
        guard let data = defaults.data(forKey: storageKey) else { return nil }
        return try? JSONDecoder().decode(FocusSession.self, from: data)
    }
}
