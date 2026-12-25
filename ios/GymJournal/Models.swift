import Foundation
import SwiftData

// The same five-table design as the website, minus users: everything here belongs to whoever owns the phone.
// `uid` gives lists a steady identity, because SwiftData changes its own ids the first time something is saved.

@Model
final class Exercise {
    var uid = UUID()
    var name: String
    var isOwn: Bool                                   // false for the common exercises that come with the app
    @Relationship(deleteRule: .cascade, inverse: \Entry.exercise) var entries: [Entry] = []

    init(name: String, isOwn: Bool) {
        self.name = name
        self.isOwn = isOwn
    }
}

@Model
final class Workout {
    var uid = UUID()
    var name: String
    var startedAt: Date
    var endedAt: Date?                                // nil while the workout is still going
    var notes: String
    @Relationship(deleteRule: .cascade, inverse: \Entry.workout) var entries: [Entry] = []

    init(name: String, startedAt: Date, endedAt: Date? = nil, notes: String = "") {
        self.name = name
        self.startedAt = startedAt
        self.endedAt = endedAt
        self.notes = notes
    }

    var sortedEntries: [Entry] { entries.sorted { $0.position < $1.position } }
    var filledSets: Int { entries.reduce(0) { $0 + $1.filledSets.count } }
    var emptySets: Int { entries.reduce(0) { $0 + $1.sets.count } - filledSets }
}

/// One exercise inside one workout.
@Model
final class Entry {
    var uid = UUID()
    var position: Int
    var workout: Workout?
    var exercise: Exercise?
    @Relationship(deleteRule: .cascade, inverse: \LoggedSet.entry) var sets: [LoggedSet] = []

    init(position: Int) {
        self.position = position
    }

    var name: String { exercise?.name ?? "" }
    var sortedSets: [LoggedSet] { sets.sorted { $0.number < $1.number } }
    var filledSets: [LoggedSet] { sortedSets.filter { $0.reps != nil } }
}

@Model
final class LoggedSet {
    var uid = UUID()
    var number: Int
    var weightLb: Double?                             // always pounds; nil means bodyweight
    var reps: Int?                                    // nil means not filled in; dropped when the workout ends
    var entry: Entry?

    init(number: Int, weightLb: Double? = nil, reps: Int? = nil) {
        self.number = number
        self.weightLb = weightLb
        self.reps = reps
    }
}
