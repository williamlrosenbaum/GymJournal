import SwiftData
import SwiftUI

@main
struct GymJournalApp: App {
    private let store: Result<ModelContainer, Error>

    init() {
        store = Result { try Self.openStore() }
    }

    var body: some Scene {
        WindowGroup {
            switch store {
            case .success(let container):
                RootView().modelContainer(container)
            case .failure:
                ContentUnavailableView("Gym Journal couldn't open your workouts", systemImage: "exclamationmark.triangle",
                                       description: Text("Check that your iPhone has free storage, then close the app and open it again. Don't delete the app, because that also deletes your workouts."))
            }
        }
    }

    @MainActor
    private static func openStore() throws -> ModelContainer {
        var inMemory = false
        #if DEBUG
        // Used by the automatic tests, so they never touch real workouts.
        inMemory = CommandLine.arguments.contains("-test-data")
        if inMemory, let id = Bundle.main.bundleIdentifier { UserDefaults.standard.removePersistentDomain(forName: id) }
        #endif
        let container = try ModelContainer(for: Exercise.self, Workout.self, Entry.self, LoggedSet.self,
                                           configurations: ModelConfiguration(isStoredInMemoryOnly: inMemory))
        let journal = Journal(context: container.mainContext)
        try journal.setUp()
        #if DEBUG
        if inMemory { try journal.addSampleWorkouts() }
        #endif
        return container
    }
}

enum Appearance: String, CaseIterable, Identifiable {
    case automatic, light, dark

    var id: String { rawValue }
    var label: String { rawValue.capitalized }
    var scheme: ColorScheme? {
        switch self {
        case .automatic: nil
        case .light: .light
        case .dark: .dark
        }
    }
}

struct RootView: View {
    @AppStorage("appearance") private var appearance = Appearance.automatic
    @State private var saveProblem = SaveProblem.shared

    var body: some View {
        TabView {
            HomeView().tabItem { Label("Workout", systemImage: "dumbbell.fill") }
            PastWorkoutsView().tabItem { Label("History", systemImage: "calendar") }
            ExercisesView().tabItem { Label("Exercises", systemImage: "list.bullet") }
            SettingsView().tabItem { Label("Settings", systemImage: "gearshape") }
        }
        .tint(.ink)
        .preferredColorScheme(appearance.scheme)
        .alert("Your last change wasn't saved", isPresented: $saveProblem.isShowing) {
            Button("OK", role: .cancel) {}
        } message: {
            Text("Check that your iPhone has free storage, then make the change again.")
        }
    }
}
