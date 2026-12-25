import Foundation
import Observation
import SwiftData

/// Shown as an alert if the phone ever refuses to save, so a lost set is never silent.
@MainActor @Observable
final class SaveProblem {
    static let shared = SaveProblem()
    var isShowing = false
}

/// Every change to the data goes through here. The screens only read.
@MainActor
struct Journal {
    let context: ModelContext

    func save() {
        do { try context.save() } catch { SaveProblem.shared.isShowing = true }
    }

    // MARK: Starting up

    /// Adds any missing common exercises, and tidies up if the app was closed in the middle of an edit.
    func setUp() throws {
        let known = Set(try context.fetch(FetchDescriptor<Exercise>()).map { $0.name.lowercased() })
        for name in commonExercises where !known.contains(name.lowercased()) {
            context.insert(Exercise(name: name, isOwn: false))
        }
        for workout in try finishedWorkouts() { removeEmptySets(from: workout) }
        try context.save()
    }

    // MARK: Workouts

    func openWorkout() throws -> Workout? {
        try context.fetch(FetchDescriptor<Workout>(predicate: #Predicate { $0.endedAt == nil })).first
    }

    /// Newest first.
    func finishedWorkouts() throws -> [Workout] {
        try context.fetch(FetchDescriptor<Workout>(predicate: #Predicate { $0.endedAt != nil },
                                                   sortBy: [SortDescriptor(\.startedAt, order: .reverse)]))
    }

    /// Starts a workout, or returns the one already going.
    func startWorkout(at now: Date = .now) throws -> Workout {
        if let workout = try openWorkout() { return workout }
        let workout = Workout(name: "\(now.formatted(.dateTime.weekday(.wide))) workout", startedAt: now)
        context.insert(workout)
        save()
        return workout
    }

    func rename(_ workout: Workout, to text: String) throws {
        let name = try cleanName(text, what: "a workout name")
        guard name != workout.name else { return }
        workout.name = name
        save()
    }

    func saveNotes(_ notes: String, for workout: Workout) {
        workout.notes = String(notes.prefix(Limits.notes))
        save()
    }

    /// Marks the workout as finished. Sets without reps are left out of history, and removed by `removeEmptySets`.
    func end(_ workout: Workout, at now: Date = .now) {
        workout.endedAt = now
        save()
    }

    func removeEmptySets(from workout: Workout) {
        for entry in workout.entries {
            for set in entry.sets where set.reps == nil {
                entry.sets.removeAll { $0 === set }
                context.delete(set)
            }
            if entry.sets.isEmpty { remove(entry) }
        }
    }

    func delete(_ workout: Workout) {
        context.delete(workout)
        save()
    }

    // MARK: Exercises in a workout

    /// During a workout, an exercise comes with the sets from last time already filled in.
    /// A past workout gets one empty set, so nothing is logged that wasn't done.
    func add(_ exercise: Exercise, to workout: Workout) throws {
        if workout.entries.contains(where: { $0.exercise === exercise }) { return }
        guard workout.entries.count < Limits.exercises else {
            throw BadInput("A workout can have up to \(Limits.exercises) exercises.")
        }
        let last = workout.endedAt == nil ? history(of: exercise).first?.filledSets ?? [] : []
        let entry = Entry(position: (workout.entries.map(\.position).max() ?? 0) + 1)
        context.insert(entry)
        entry.exercise = exercise
        entry.workout = workout
        if last.isEmpty {
            insertSet(number: 1, weightLb: nil, reps: nil, into: entry)
        } else {
            for (index, old) in last.enumerated() {
                insertSet(number: index + 1, weightLb: old.weightLb, reps: old.reps, into: entry)
            }
        }
        save()
    }

    /// Adds a set that starts as a copy of the one before it.
    func addSet(to entry: Entry) throws {
        guard entry.sets.count < Limits.sets else {
            throw BadInput("An exercise can have up to \(Limits.sets) sets.")
        }
        let last = entry.sortedSets.last
        insertSet(number: (last?.number ?? 0) + 1, weightLb: last?.weightLb, reps: last?.reps, into: entry)
        save()
    }

    /// Deletes a set, and its exercise too if that was the last one.
    func delete(_ set: LoggedSet) {
        let entry = set.entry
        entry?.sets.removeAll { $0 === set }
        context.delete(set)
        if let entry, entry.sets.isEmpty { remove(entry) }
        save()
    }

    func insertSet(number: Int, weightLb: Double?, reps: Int?, into entry: Entry) {
        let set = LoggedSet(number: number, weightLb: weightLb, reps: reps)
        context.insert(set)
        set.entry = entry
    }

    private func remove(_ entry: Entry) {
        entry.workout?.entries.removeAll { $0 === entry }
        entry.exercise?.entries.removeAll { $0 === entry }
        context.delete(entry)
    }

    // MARK: Exercises

    /// Every finished workout that included this exercise, newest first.
    func history(of exercise: Exercise) -> [Entry] {
        exercise.entries
            .filter { $0.workout?.endedAt != nil && !$0.filledSets.isEmpty }
            .sorted { ($0.workout?.startedAt ?? .distantPast) > ($1.workout?.startedAt ?? .distantPast) }
    }

    func findExercise(named name: String) throws -> Exercise? {
        try context.fetch(FetchDescriptor<Exercise>()).first { $0.name.lowercased() == name.lowercased() }
    }

    func createExercise(named text: String) throws -> Exercise {
        let name = try cleanName(text)
        if try findExercise(named: name) != nil { throw BadInput("You already have an exercise with that name.") }
        let exercise = Exercise(name: name, isOwn: true)
        context.insert(exercise)
        save()
        return exercise
    }

    func rename(_ exercise: Exercise, to text: String) throws {
        let name = try cleanName(text)
        if let same = try findExercise(named: name), same !== exercise {
            throw BadInput("You already have an exercise with that name.")
        }
        exercise.name = name
        save()
    }

    /// Only for exercises the person made and hasn't used, so history can't disappear with one.
    func delete(_ exercise: Exercise) {
        guard exercise.isOwn, exercise.entries.isEmpty else { return }
        context.delete(exercise)
        save()
    }
}
