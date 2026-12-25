import SwiftData
import SwiftUI

struct AddExerciseView: View {
    let workout: Workout

    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    @AppStorage("weightUnit") private var unit = WeightUnit.lb
    @Query(sort: \Exercise.name) private var exercises: [Exercise]
    @State private var search = ""
    @State private var problem: String?

    private var journal: Journal { Journal(context: context) }

    var body: some View {
        let found = exercises.filter { exercise in
            exercise.name.matches(search) && !workout.entries.contains { $0.exercise === exercise }
        }
        let doneBefore = found.compactMap { exercise in journal.history(of: exercise).first.map { (exercise, last: $0) } }
            .sorted { ($0.last.workout?.startedAt ?? .distantPast) > ($1.last.workout?.startedAt ?? .distantPast) }
        let doneIDs = Set(doneBefore.map(\.0.uid))
        let others = found.filter { !doneIDs.contains($0.uid) }

        NavigationStack {
            List {
                NavigationLink {
                    CreateExerciseView(startingName: search, button: "Save and add to workout") { add($0) }
                } label: {
                    Label("Create new exercise", systemImage: "plus").font(.body.weight(.semibold))
                }
                if !doneBefore.isEmpty {
                    Section("Done before") {
                        ForEach(doneBefore, id: \.0.uid) { exercise, last in
                            row(exercise, detail: "Last: \(summary(last.filledSets, unit: unit))")
                        }
                    }
                }
                if !others.isEmpty {
                    Section(doneBefore.isEmpty ? "All exercises" : "More exercises") {
                        ForEach(others, id: \.uid) { row($0, detail: nil) }
                    }
                }
                if found.isEmpty { Text("No match. You can create it above.").foregroundStyle(Color.muted) }
            }
            .listStyle(.plain)
            .searchable(text: $search, placement: .navigationBarDrawer(displayMode: .always), prompt: "Search exercises")
            .navigationTitle("Add exercise")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } } }
            .alert(problem ?? "", isPresented: Binding(get: { problem != nil }, set: { if !$0 { problem = nil } })) {
                Button("OK", role: .cancel) {}
            }
        }
        .tint(.ink)
    }

    private func row(_ exercise: Exercise, detail: String?) -> some View {
        Button { add(exercise) } label: {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text(exercise.name).font(.body.weight(.semibold)).foregroundStyle(Color.ink)
                    if let detail { Text(detail).font(.subheadline).foregroundStyle(Color.muted) }
                }
                Spacer()
                Image(systemName: "plus").foregroundStyle(Color.ink)
            }
            .frame(minHeight: 44)
            .contentShape(Rectangle())
        }
        .accessibilityIdentifier("add-\(exercise.name)")
    }

    private func add(_ exercise: Exercise) {
        do {
            try journal.add(exercise, to: workout)
            dismiss()
        } catch {
            problem = error.localizedDescription
        }
    }
}

extension String {
    /// True if every word typed in a search box appears somewhere in this text.
    func matches(_ search: String) -> Bool {
        search.split(whereSeparator: \.isWhitespace).allSatisfy { localizedCaseInsensitiveContains($0) }
    }
}

struct CreateExerciseView: View {
    var button = "Save exercise"
    let onCreate: (Exercise) -> Void

    @Environment(\.modelContext) private var context
    @State private var name: String
    @State private var problem: String?
    @FocusState private var isTyping: Bool

    init(startingName: String = "", button: String = "Save exercise", onCreate: @escaping (Exercise) -> Void) {
        self.button = button
        self.onCreate = onCreate
        _name = State(initialValue: startingName)
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                TextField("Exercise name", text: $name)
                    .textInputAutocapitalization(.words)
                    .submitLabel(.done)
                    .focused($isTyping)
                    .onSubmit(create)
                    .modifier(FieldBox())
                ProblemText(text: problem)
                Text("For bodyweight moves, leave the weight blank when you log a set.")
                    .font(.subheadline).foregroundStyle(Color.muted)
                Button(button, action: create).buttonStyle(.big(.filled))
            }
            .padding(20)
        }
        .background(Color.paper)
        .navigationTitle("Create new exercise")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear { isTyping = true }
    }

    private func create() {
        do { onCreate(try Journal(context: context).createExercise(named: name)) } catch { problem = error.localizedDescription }
    }
}
