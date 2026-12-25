import SwiftUI

// MARK: - Focus timer tab
// Study in focused blocks (25 minutes by default) with short
// breaks. Finished focus time is added to the chosen task.
struct FocusTimerView: View {
    @EnvironmentObject private var store: StudyStore

    @AppStorage("focusMinutes") private var focusMinutes = 25
    @AppStorage("breakMinutes") private var breakMinutes = 5

    // The timer itself lives in FocusTimer, so it keeps going (and is
    // saved) when this tab isn't showing or iOS closes the app.
    @EnvironmentObject private var timer: FocusTimer
    @State private var now = Date()

    // Ticks twice a second to update the clock.
    private let ticker = Timer.publish(every: 0.5, on: .main, in: .common).autoconnect()

    private var isRunning: Bool { timer.isRunning }
    private var isIdle: Bool { timer.isIdle }
    private var isBreak: Bool { timer.isBreak }
    private var sessionsDone: Int { timer.sessionsDone }

    // Length of the block on screen: as it was started, or the
    // current setting when nothing has started yet.
    private var phaseLength: TimeInterval {
        let minutes = isIdle ? (isBreak ? breakMinutes : focusMinutes) : timer.session.phaseMinutes
        return Double(minutes) * 60
    }

    private var remaining: TimeInterval {
        timer.session.remaining(at: now, idleLength: phaseLength)
    }

    private var progress: Double {
        guard phaseLength > 0 else { return 0 }
        return 1 - remaining / phaseLength
    }

    private var phaseColor: Color { isBreak ? .green : .indigo }

    private var upcomingItems: [Assessment] {
        // The linked task stays in the list even once it's ticked off,
        // since the choice is now remembered between launches.
        store.items
            .filter { !$0.isCompleted || $0.id == timer.linkedItemID }
            .sorted { $0.dueDate < $1.dueDate }
    }

    private var timeText: String {
        let total = Int(remaining.rounded(.up))
        return String(format: "%02d:%02d", total / 60, total % 60)
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 16) {
                    timerCard
                    linkCard
                    lengthsCard
                }
                .padding()
                .frame(maxWidth: 600)
                .frame(maxWidth: .infinity)
            }
            .background(Color(.systemGroupedBackground))
            .navigationTitle("Focus")
            .onAppear {
                now = Date()
                // Forget a linked task that has since been deleted.
                if let id = timer.linkedItemID, !store.items.contains(where: { $0.id == id }) {
                    timer.linkedItemID = nil
                }
            }
            .onReceive(ticker) { time in
                now = time
                if let endDate = timer.session.endDate, time >= endDate {
                    withAnimation { timer.catchUp(now: time) }
                }
            }
        }
    }

    private var timerCard: some View {
        VStack(spacing: 20) {
            Text(isBreak ? "Break time" : "Focus time")
                .font(.title2)
                .bold()
                .foregroundStyle(phaseColor)

            ZStack {
                Circle()
                    .stroke(phaseColor.opacity(0.15), lineWidth: 18)
                Circle()
                    .trim(from: 0, to: progress)
                    .stroke(phaseColor, style: StrokeStyle(lineWidth: 18, lineCap: .round))
                    .rotationEffect(.degrees(-90))
                    .animation(.linear(duration: 0.5), value: progress)
                Text(timeText)
                    .font(.system(size: 56, weight: .bold, design: .rounded))
                    .monospacedDigit()
            }
            .frame(width: 260, height: 260)

            HStack(spacing: 16) {
                Button(isRunning ? "Pause" : (isIdle ? "Start" : "Resume")) {
                    if isRunning {
                        pause()
                    } else {
                        start()
                    }
                }
                .buttonStyle(.borderedProminent)
                .tint(phaseColor)
                .controlSize(.large)

                Button("Reset") { reset() }
                    .buttonStyle(.bordered)
                    .controlSize(.large)
                    .disabled(isIdle)

                Button(isBreak ? "Skip break" : "Skip") { withAnimation { timer.skip() } }
                    .buttonStyle(.bordered)
                    .controlSize(.large)
            }

            if sessionsDone > 0 {
                Text("Focus sessions completed: \(sessionsDone)")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
        }
        .frame(maxWidth: .infinity)
        .card()
    }

    private var linkCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Studying for")
                .font(.headline)

            Picker("Studying for", selection: $timer.linkedItemID) {
                Text("Nothing in particular").tag(UUID?.none)
                ForEach(upcomingItems) { item in
                    Text("\(store.subject(for: item).name): \(item.title)")
                        .tag(UUID?.some(item.id))
                }
            }
            .pickerStyle(.menu)

            if let id = timer.linkedItemID, let item = store.items.first(where: { $0.id == id }) {
                Text("Studied so far: \(formatMinutes(item.studyMinutes))")
                    .font(.subheadline)
            }

            Text("Finished focus sessions add study time to this task.")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .card()
    }

    private var lengthsCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Timer lengths")
                .font(.headline)
            Stepper("Focus: \(focusMinutes) min", value: $focusMinutes, in: 5...90, step: 5)
            Stepper("Break: \(breakMinutes) min", value: $breakMinutes, in: 1...30)
            if !isIdle {
                Text("Reset the timer to change these.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .disabled(!isIdle)
        .card()
    }

    // ---- Timer controls ----
    private func start() {
        now = Date()
        timer.start(focusMinutes: focusMinutes, breakMinutes: breakMinutes, now: now)
    }

    private func pause() {
        now = Date()
        timer.pause(now: now)
    }

    private func reset() {
        timer.reset()
    }
}
