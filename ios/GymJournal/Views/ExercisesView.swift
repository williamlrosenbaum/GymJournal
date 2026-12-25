import SwiftData
import SwiftUI

/// Exercises the person has done, and ones they made.
struct ExercisesView: View {
    @Environment(\.modelContext) private var context
    @AppStorage("weightUnit") private var unit = WeightUnit.lb
    @Query(sort: \Exercise.name) private var exercises: [Exercise]
    @State private var search = ""
    @State private var isCreating = false

    var body: some View {
        let journal = Journal(context: context)
        let mine = exercises.map { ($0, last: journal.history(of: $0).first) }.filter { $0.0.isOwn || $0.last != nil }
        let found = mine.filter { $0.0.name.matches(search) }

        NavigationStack {
            List {
                if mine.isEmpty {
                    Text("Exercises you've done, and ones you create, will show up here.").foregroundStyle(Color.muted)
                } else if found.isEmpty {
                    Text("No match.").foregroundStyle(Color.muted)
                }
                ForEach(found, id: \.0.uid) { exercise, last in
                    NavigationLink(value: exercise) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(exercise.name).font(.body.weight(.semibold))
                            Text(last.map { "\($0.workout?.startedAt.day ?? ""): \(summary($0.filledSets, unit: unit))" } ?? "Not done yet")
                                .font(.subheadline).foregroundStyle(Color.muted)
                        }
                        .padding(.vertical, 4)
                    }
                }
            }
            .listStyle(.plain)
            .searchable(text: $search, prompt: "Search your exercises")
            .navigationTitle("Your exercises")
            .toolbar {
                ToolbarItem(placement: .primaryAction) {
                    Button("Create new exercise", systemImage: "plus") { isCreating = true }
                }
            }
            .navigationDestination(for: Exercise.self) { ExerciseView(exercise: $0) }
            .navigationDestination(for: Workout.self) { WorkoutView(workout: $0) }
            .sheet(isPresented: $isCreating) {
                NavigationStack {
                    CreateExerciseView { _ in isCreating = false }
                        .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { isCreating = false } } }
                }
                .tint(.ink)
            }
        }
    }
}

private struct ExerciseView: View {
    let exercise: Exercise

    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    @State private var isRenaming = false
    @State private var isDeleting = false
    @State private var newName = ""
    @State private var problem: String?
    @State private var deleteOnLeaving = false

    var body: some View {
        HistoryList(entries: Journal(context: context).history(of: exercise), linked: true)
            .navigationTitle(exercise.name)
            .toolbar {
                if exercise.isOwn {
                    Menu("Edit") {
                        Button("Rename", systemImage: "pencil") { newName = exercise.name; isRenaming = true }
                        if exercise.entries.isEmpty {
                            Button("Delete", systemImage: "trash", role: .destructive) { isDeleting = true }
                        }
                    }
                }
            }
            .alert("Rename exercise", isPresented: $isRenaming) {
                TextField("Exercise name", text: $newName)
                Button("Save", action: rename)
                Button("Cancel", role: .cancel) {}
            }
            .alert(problem ?? "", isPresented: Binding(get: { problem != nil }, set: { if !$0 { problem = nil } })) {
                Button("OK", role: .cancel) {}
            }
            .confirmationDialog("Delete this exercise?", isPresented: $isDeleting, titleVisibility: .visible) {
                Button("Delete exercise", role: .destructive) { deleteOnLeaving = true; dismiss() }
            }
            .onDisappear { if deleteOnLeaving { Journal(context: context).delete(exercise) } }
    }

    private func rename() {
        do { try Journal(context: context).rename(exercise, to: newName) } catch { problem = error.localizedDescription }
    }
}
