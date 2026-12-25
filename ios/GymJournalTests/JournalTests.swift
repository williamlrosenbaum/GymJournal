import SwiftData
import XCTest
@testable import GymJournal

@MainActor
final class JournalTests: XCTestCase {
    private var container: ModelContainer!
    private var journal: Journal!

    override func setUp() async throws {
        (container, journal) = try newPhone()
    }

    private func newPhone() throws -> (ModelContainer, Journal) {
        let container = try ModelContainer(for: Exercise.self, Workout.self, Entry.self, LoggedSet.self,
                                           configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        let journal = Journal(context: container.mainContext)
        try journal.setUp()
        return (container, journal)
    }

    private func exercise(_ name: String) throws -> Exercise { try XCTUnwrap(journal.findExercise(named: name)) }

    /// Logs a finished workout with one exercise.
    @discardableResult
    private func log(_ name: String, _ sets: [(Double?, Int?)], at start: Date) throws -> Workout {
        let workout = try journal.startWorkout(at: start)
        try journal.add(exercise(name), to: workout)
        let entry = try XCTUnwrap(workout.entries.first)
        while entry.sets.count > 1 { journal.delete(entry.sortedSets[0]) }
        for index in sets.indices {
            if index > 0 { try journal.addSet(to: entry) }
            entry.sortedSets[index].weightLb = sets[index].0
            entry.sortedSets[index].reps = sets[index].1
        }
        journal.end(workout, at: start.addingTimeInterval(3600))
        journal.removeEmptySets(from: workout)
        journal.save()
        return workout
    }

    private let monday = Date(timeIntervalSince1970: 1_797_285_600)

    // MARK: Weights, reps and names

    func testWeights() throws {
        XCTAssertEqual(WeightUnit.lb.show(185), "185")
        XCTAssertEqual(WeightUnit.lb.show(100), "100")
        XCTAssertEqual(WeightUnit.lb.show(nil), "")
        XCTAssertEqual(WeightUnit.kg.show(185), "83.91")
        XCTAssertEqual(try WeightUnit.lb.read("42,5", current: nil), 42.5)
        XCTAssertNil(try WeightUnit.lb.read("0", current: 50))
        XCTAssertNil(try WeightUnit.lb.read(" ", current: 50))
        XCTAssertEqual(try XCTUnwrap(WeightUnit.kg.read("100", current: nil)), 220.46226218, accuracy: 0.0001)
        XCTAssertEqual(try WeightUnit.kg.read("83.91", current: 185), 185, "an unchanged weight isn't rounded again")
        for bad in ["abc", "1.2.3", "-5", "1e3", "2501", "nan", "."] {
            XCTAssertThrowsError(try WeightUnit.lb.read(bad, current: nil), bad)
        }
    }

    func testReps() throws {
        XCTAssertEqual(try readReps("8"), 8)
        XCTAssertNil(try readReps(""))
        for bad in ["0", "1001", "8.5", "-1", "x"] { XCTAssertThrowsError(try readReps(bad), bad) }
    }

    func testNames() throws {
        XCTAssertEqual(try cleanName("  Zercher   Squat "), "Zercher Squat")
        XCTAssertThrowsError(try cleanName("   "))
        XCTAssertThrowsError(try cleanName(String(repeating: "a", count: 61)))
    }

    func testSummary() {
        let sets = [LoggedSet(number: 1, weightLb: 185, reps: 8), LoggedSet(number: 2, weightLb: 185, reps: 6), LoggedSet(number: 3, reps: 1)]
        XCTAssertEqual(summary(sets, unit: .lb), "185 × 8, 6 · 1 rep")
    }

    // MARK: Workouts

    func testOnlyOneWorkoutAtATime() throws {
        let first = try journal.startWorkout()
        XCTAssertTrue(try journal.startWorkout() === first)
    }

    func testLastTimesSetsAreFilledIn() throws {
        try log("Bench Press", [(185, 8), (185, 6)], at: monday)
        try log("Bench Press", [(190, 5)], at: monday.addingTimeInterval(86_400))
        let workout = try journal.startWorkout()
        try journal.add(exercise("Bench Press"), to: workout)
        XCTAssertEqual(workout.entries.first?.sortedSets.map(\.weightLb), [190])
        XCTAssertEqual(workout.entries.first?.sortedSets.map(\.reps), [5])
        try journal.add(exercise("bench press"), to: workout)
        XCTAssertEqual(workout.entries.count, 1, "the same exercise isn't added twice")
    }

    func testPastWorkoutGetsAnEmptySet() throws {
        let past = try log("Squat", [(225, 5)], at: monday)
        try log("Bench Press", [(185, 8)], at: monday.addingTimeInterval(86_400))
        try journal.add(exercise("Bench Press"), to: past)
        XCTAssertEqual(past.sortedEntries.last?.sets.map(\.reps), [nil])
        journal.removeEmptySets(from: past)
        journal.save()
        XCTAssertEqual(past.entries.map(\.name), ["Squat"])
    }

    func testEndingDropsSetsWithoutReps() throws {
        let workout = try log("Squat", [(225, 5), (225, nil), (225, 3)], at: monday)
        XCTAssertEqual(workout.entries.first?.sortedSets.map(\.reps), [5, 3])
        XCTAssertNil(try journal.openWorkout())
    }

    func testNewSetCopiesTheOneBefore() throws {
        let workout = try journal.startWorkout()
        try journal.add(exercise("Squat"), to: workout)
        let entry = try XCTUnwrap(workout.entries.first)
        entry.sets[0].weightLb = 100
        entry.sets[0].reps = 10
        try journal.addSet(to: entry)
        XCTAssertEqual(entry.sortedSets.map(\.reps), [10, 10])
        XCTAssertEqual(entry.sortedSets.map(\.number), [1, 2])
    }

    func testDeletingTheLastSetRemovesTheExercise() throws {
        let workout = try journal.startWorkout()
        try journal.add(exercise("Squat"), to: workout)
        journal.delete(try XCTUnwrap(workout.entries.first?.sets.first))
        XCTAssertTrue(workout.entries.isEmpty)
        XCTAssertEqual(try container.mainContext.fetchCount(FetchDescriptor<Entry>()), 0)
    }

    func testDeletingAWorkoutKeepsItsExercises() throws {
        journal.delete(try log("Squat", [(225, 5)], at: monday))
        XCTAssertEqual(try container.mainContext.fetchCount(FetchDescriptor<LoggedSet>()), 0)
        XCTAssertTrue(journal.history(of: try exercise("Squat")).isEmpty)
    }

    // MARK: Exercises

    func testCommonExercisesAreAddedOnce() throws {
        try journal.setUp()
        XCTAssertEqual(try container.mainContext.fetchCount(FetchDescriptor<Exercise>()), commonExercises.count)
    }

    func testOwnExercises() throws {
        let mine = try journal.createExercise(named: "Zercher Squat")
        XCTAssertThrowsError(try journal.createExercise(named: "zercher squat"))
        XCTAssertThrowsError(try journal.rename(mine, to: "Squat"))
        try journal.rename(mine, to: "zercher squat")
        XCTAssertEqual(mine.name, "zercher squat")
        try log("zercher squat", [(95, 5)], at: monday)
        journal.delete(mine)
        XCTAssertNotNil(try journal.findExercise(named: "zercher squat"), "a used exercise can't be deleted")
    }

    // MARK: Backups

    func testBackupComesBackTheSame() throws {
        _ = try journal.createExercise(named: "Zercher Squat")
        let workout = try log("Pull-Up", [(nil, 10), (22.5, 8)], at: monday)
        journal.saveNotes("Felt \"good\" 💪", for: workout)
        let file = try journal.makeBackup()

        let (otherContainer, other) = try newPhone()
        defer { withExtendedLifetime(otherContainer) {} }   // its data goes away as soon as nothing holds it
        let first = try other.bringIn(file)
        XCTAssertEqual([first.added, first.skipped], [1, 0])
        let again = try other.bringIn(file)
        XCTAssertEqual([again.added, again.skipped], [0, 1])

        let copy = try XCTUnwrap(other.finishedWorkouts().first)
        XCTAssertEqual(copy.startedAt, monday)
        XCTAssertEqual(copy.notes, "Felt \"good\" 💪")
        XCTAssertEqual(copy.entries.first?.sortedSets.map(\.weightLb), [nil, 22.5])
        XCTAssertEqual(try other.findExercise(named: "Zercher Squat")?.isOwn, true)
        XCTAssertEqual(try other.findExercise(named: "Pull-Up")?.isOwn, false)
        XCTAssertEqual(try other.makeBackup(), file)
    }

    /// The same text is checked in the website's tests, so the two can't drift apart.
    func testFileFromTheWebsite() throws {
        let file = try Data(contentsOf: XCTUnwrap(Bundle(for: Self.self).url(forResource: "website-export", withExtension: "json")))
        XCTAssertEqual(try journal.bringIn(file).added, 1)
        let workout = try XCTUnwrap(journal.finishedWorkouts().first)
        XCTAssertEqual(workout.name, "Push day")
        XCTAssertEqual(workout.sortedEntries.map(\.name), ["Bench Press", "Zercher Squat"])
        XCTAssertEqual(workout.sortedEntries.first?.sortedSets.map(\.weightLb), [185, nil])
        XCTAssertEqual(Calendar.current.component(.hour, from: workout.startedAt), 17)
    }

    func testBadFilesAddNothing() throws {
        let good = #"{"name":"A","started_at":"2026-12-01 10:00:00","ended_at":"2026-12-01 11:00:00","notes":"","exercises":[]}"#
        let badReps = #"{"name":"B","started_at":"2026-12-02 10:00:00","ended_at":"2026-12-02 11:00:00","notes":"","exercises":[{"name":"Squat","sets":[{"weight_lb":5,"reps":0}]}]}"#
        let badDate = good.replacingOccurrences(of: "2026-12-01 10:00:00", with: "yesterday")
        func file(_ workouts: String, app: String = "Gym Journal", version: Int = 1) -> Data {
            Data(#"{"app":"\#(app)","version":\#(version),"own_exercises":["New One"],"workouts":[\#(workouts)]}"#.utf8)
        }
        for bad in [Data("hello".utf8), file(good, app: "Other"), file(good, version: 2), file(good + "," + badReps), file(good + "," + badDate)] {
            XCTAssertThrowsError(try journal.bringIn(bad))
        }
        XCTAssertTrue(try journal.finishedWorkouts().isEmpty)
        XCTAssertNil(try journal.findExercise(named: "New One"))
        XCTAssertEqual(try journal.bringIn(file(good)).added, 1)
    }
}
