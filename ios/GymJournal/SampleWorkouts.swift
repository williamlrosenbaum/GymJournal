#if DEBUG
import Foundation

extension Journal {
    /// Three weeks of made-up workouts, the same ones as the website's demo. Only used by the automatic tests.
    func addSampleWorkouts() throws {
        let plan: [(daysAgo: Int, name: String, exercises: [(String, Double?, [Int])])] = [
            (2, "Push day", [("Bench Press", 185, [8, 8, 6]), ("Overhead Press", 105, [8, 7, 6]), ("Triceps Pushdown", 60, [12, 12, 10])]),
            (4, "Pull day", [("Deadlift", 275, [5, 5, 5]), ("Pull-Up", nil, [10, 8, 7]), ("Barbell Row", 145, [8, 8, 8])]),
            (6, "Leg day", [("Squat", 225, [6, 6, 5]), ("Romanian Deadlift", 185, [8, 8, 8]), ("Standing Calf Raise", 135, [12, 12, 12])]),
        ]
        for week in 0..<3 {
            for day in plan {
                let start = Date.now.addingTimeInterval(-86_400 * Double(day.daysAgo + 7 * week))
                let workout = Workout(name: day.name, startedAt: start, endedAt: start.addingTimeInterval(55 * 60))
                context.insert(workout)
                for (index, item) in day.exercises.enumerated() {
                    let entry = Entry(position: index + 1)
                    context.insert(entry)
                    entry.exercise = try findExercise(named: item.0)
                    entry.workout = workout
                    for (number, reps) in item.2.enumerated() {
                        insertSet(number: number + 1, weightLb: item.1.map { $0 - Double(5 * week) }, reps: reps, into: entry)
                    }
                }
            }
        }
        try context.save()
    }
}
#endif
