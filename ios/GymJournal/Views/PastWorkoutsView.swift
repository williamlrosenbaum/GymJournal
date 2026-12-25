import SwiftData
import SwiftUI

struct PastWorkoutsView: View {
    @Query(filter: #Predicate<Workout> { $0.endedAt != nil }, sort: \Workout.startedAt, order: .reverse) private var workouts: [Workout]

    /// Workouts are already newest first, so each month is one run of neighbours.
    private var months: [(name: String, workouts: [Workout])] {
        var months: [(name: String, workouts: [Workout])] = []
        for workout in workouts {
            let name = workout.startedAt.month
            if months.last?.name == name {
                months[months.count - 1].workouts.append(workout)
            } else {
                months.append((name, [workout]))
            }
        }
        return months
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 16) {
                    if workouts.isEmpty {
                        Text("Your finished workouts will show up here.").foregroundStyle(Color.muted)
                    }
                    ForEach(months, id: \.name) { month in
                        Text(month.name).font(.title3.bold()).padding(.top, 4)
                        ForEach(month.workouts, id: \.uid) { workout in
                            NavigationLink(value: workout) { WorkoutCard(workout: workout) }.buttonStyle(.plain)
                        }
                    }
                }
                .padding(20)
            }
            .background(Color.paper)
            .navigationTitle("Past workouts")
            .navigationDestination(for: Workout.self) { WorkoutView(workout: $0) }
        }
    }
}
