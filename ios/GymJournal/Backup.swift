import Foundation
import SwiftData
import SwiftUI
import UniformTypeIdentifiers

/// The file made by "Back up" here and by "Download my workouts" on the website. Both use the same layout.
struct Backup: Codable {
    struct WorkoutCopy: Codable {
        var name: String
        var startedAt: String
        var endedAt: String
        var notes: String
        var exercises: [ExerciseCopy]
    }
    struct ExerciseCopy: Codable {
        var name: String
        var sets: [SetCopy]
    }
    struct SetCopy: Codable {
        var weightLb: Double?
        var reps: Int
    }

    var app = Backup.appName
    var version = Backup.newestVersion
    var ownExercises: [String]
    var workouts: [WorkoutCopy]

    static let appName = "Gym Journal"
    static let newestVersion = 1

    static let coder: (encoder: JSONEncoder, decoder: JSONDecoder) = {
        let encoder = JSONEncoder(), decoder = JSONDecoder()
        encoder.keyEncodingStrategy = .convertToSnakeCase
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        return (encoder, decoder)
    }()

    /// Dates are clock times, such as 2026-12-21 18:05:00, the same as in the website's database.
    static func dates() -> DateFormatter {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.dateFormat = "yyyy-MM-dd HH:mm:ss"
        return formatter
    }

    static func read(_ data: Data) throws -> Backup {
        guard let backup = try? coder.decoder.decode(Backup.self, from: data), backup.app == appName else {
            throw BadInput("That isn't a Gym Journal backup file.")
        }
        guard backup.version <= newestVersion else {
            throw BadInput("That file is from a newer version of Gym Journal. Update the app, then try again.")
        }
        return backup
    }
}

extension Journal {
    /// Every finished workout and every exercise the person made.
    func makeBackup() throws -> Data {
        let dates = Backup.dates()
        let own = try context.fetch(FetchDescriptor<Exercise>(predicate: #Predicate { $0.isOwn }, sortBy: [SortDescriptor(\.name)]))
        let workouts = try finishedWorkouts().map { workout in
            Backup.WorkoutCopy(
                name: workout.name,
                startedAt: dates.string(from: workout.startedAt),
                endedAt: dates.string(from: workout.endedAt ?? workout.startedAt),
                notes: workout.notes,
                exercises: workout.sortedEntries.filter { !$0.filledSets.isEmpty }.map { entry in
                    Backup.ExerciseCopy(name: entry.name, sets: entry.filledSets.map {
                        Backup.SetCopy(weightLb: $0.weightLb, reps: $0.reps ?? 0)
                    })
                })
        }
        return try Backup.coder.encoder.encode(Backup(ownExercises: own.map(\.name), workouts: workouts))
    }

    /// Adds the workouts in a file to the ones already here. A workout that started at the same second
    /// is already here, so it is skipped and the same file can safely be brought in twice.
    /// Everything is checked before anything is added.
    func bringIn(_ data: Data) throws -> (added: Int, skipped: Int) {
        let backup = try Backup.read(data)
        let dates = Backup.dates()
        let broken = BadInput("Part of that file is damaged, so nothing was added.")

        var checked: [(copy: Backup.WorkoutCopy, name: String, start: Date, end: Date)] = []
        for copy in backup.workouts {
            guard let start = dates.date(from: copy.startedAt), let end = dates.date(from: copy.endedAt),
                  let name = try? cleanName(copy.name), copy.notes.count <= Limits.notes else { throw broken }
            for exercise in copy.exercises {
                guard (try? cleanName(exercise.name)) != nil else { throw broken }
                for set in exercise.sets {
                    guard (1...Limits.reps).contains(set.reps), (0...Limits.weightLb).contains(set.weightLb ?? 0) else { throw broken }
                }
            }
            checked.append((copy, name, start, end))
        }
        let ownNames = try backup.ownExercises.map { text in
            guard let name = try? cleanName(text) else { throw broken }
            return name
        }

        var exercises: [String: Exercise] = [:]
        for exercise in try context.fetch(FetchDescriptor<Exercise>()) { exercises[exercise.name.lowercased()] = exercise }
        func exercise(named name: String) -> Exercise {
            if let known = exercises[name.lowercased()] { return known }
            let new = Exercise(name: name, isOwn: true)
            context.insert(new)
            exercises[name.lowercased()] = new
            return new
        }
        for name in ownNames { _ = exercise(named: name) }

        var here = Set(try context.fetch(FetchDescriptor<Workout>()).map { dates.string(from: $0.startedAt) })
        var added = 0
        for item in checked where here.insert(item.copy.startedAt).inserted {
            let workout = Workout(name: item.name, startedAt: item.start, endedAt: item.end, notes: item.copy.notes)
            context.insert(workout)
            for (index, copy) in item.copy.exercises.enumerated() where !copy.sets.isEmpty {
                let entry = Entry(position: index + 1)
                context.insert(entry)
                entry.exercise = exercise(named: (try? cleanName(copy.name)) ?? copy.name)
                entry.workout = workout
                for (number, set) in copy.sets.enumerated() {
                    insertSet(number: number + 1, weightLb: set.weightLb == 0 ? nil : set.weightLb, reps: set.reps, into: entry)
                }
            }
            added += 1
        }
        do { try context.save() } catch {
            context.rollback()
            throw BadInput("Your iPhone couldn't save the workouts. Check that it has free storage, then try again.")
        }
        return (added, checked.count - added)
    }
}

/// Lets the system "save to Files" screen write a backup.
struct BackupFile: FileDocument {
    static let readableContentTypes = [UTType.json]
    let data: Data

    init(data: Data) { self.data = data }
    init(configuration: ReadConfiguration) throws { data = configuration.file.regularFileContents ?? Data() }
    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper { FileWrapper(regularFileWithContents: data) }
}
