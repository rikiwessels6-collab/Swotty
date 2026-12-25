import SwiftUI

// The app's name. Change it here and it updates the
// Settings screen, the Calendar app and calendar events.
// (The name under the icon is set in project.yml / App Settings.)
let appName = "Swotty"
let appVersion = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "1.0"

// MARK: - App launcher
@main
struct SwottyApp: App {
    @StateObject private var store: StudyStore
    @StateObject private var focusTimer: FocusTimer
    @AppStorage("appearance") private var appearance: AppearanceMode = .system
    @AppStorage("accentColour") private var accent: SubjectColour = .indigo
    @Environment(\.scenePhase) private var scenePhase

    init() {
        // The Focus timer adds finished study time to the store, so it's
        // made here with the store rather than inside the Focus tab.
        let store = StudyStore()
        _store = StateObject(wrappedValue: store)
        _focusTimer = StateObject(wrappedValue: FocusTimer(store: store))
    }

    var body: some Scene {
        WindowGroup {
            ContentView()
                .environmentObject(store)
                .environmentObject(focusTimer)
                .preferredColorScheme(appearance.colorScheme)
                .tint(accent.color)            // buttons, toggles, tab bar
                .fontDesign(.rounded)          // softer, friendlier text
        }
        .onChange(of: scenePhase) { phase in
            guard phase == .active else { return }
            // A focus block may have ended while the app was away.
            focusTimer.catchUp()
            // Reminders that didn't fit under iOS's limit move in as
            // earlier ones go off.
            store.replanNotifications()
        }
    }
}
