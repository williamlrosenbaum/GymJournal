import SwiftData
import SwiftUI

struct HomeView: View {
    @Environment(\.modelContext) private var context
    @Query(filter: #Predicate<Workout> { $0.endedAt == nil }) private var open: [Workout]
    @Query(HomeView.recent) private var recent: [Workout]
    @State private var path: [Workout] = []

    private static var recent: FetchDescriptor<Workout> {
        var newest = FetchDescriptor<Workout>(predicate: #Predicate { $0.endedAt != nil },
                                              sortBy: [SortDescriptor(\.startedAt, order: .reverse)])
        newest.fetchLimit = 3
        return newest
    }

    var body: some View {
        NavigationStack(path: $path) {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    Button(action: start) {
                        if let workout = open.first {
                            Text("Resume \(workout.name)")
                        } else {
                            Label("Start new workout", systemImage: "plus")
                        }
                    }
                    .buttonStyle(.big(.filled, height: 76))
                    .padding(.bottom, 8)

                    Text("Past workouts").font(.title3.bold())
                    if recent.isEmpty {
                        Text("Your finished workouts will show up here.").foregroundStyle(Color.muted)
                    }
                    ForEach(recent, id: \.uid) { workout in
                        NavigationLink(value: workout) { WorkoutCard(workout: workout) }.buttonStyle(.plain)
                    }
                }
                .padding(20)
            }
            .background(Color.paper)
            .navigationTitle("Gym Journal")
            .navigationDestination(for: Workout.self) { WorkoutView(workout: $0) }
        }
    }

    private func start() {
        do { path = [try Journal(context: context).startWorkout()] } catch { SaveProblem.shared.isShowing = true }
    }
}
