import SwiftData
import SwiftUI

/// Which box the keyboard is typing in.
enum Box: Hashable {
    case weight(UUID), reps(UUID), name, notes
}

/// The workout screen. A finished workout shows the same screen for editing.
struct WorkoutView: View {
    let workout: Workout

    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    @AppStorage("weightUnit") private var unit = WeightUnit.lb
    @FocusState private var focus: Box?

    @State private var editing: Bool                  // was already finished when this screen opened
    @State private var name: String
    @State private var notes: String
    @State private var isAdding = false
    @State private var isEnding = false
    @State private var isDeleting = false
    @State private var historyOf: Exercise?
    @State private var problem: String?
    @State private var deleteOnLeaving = false        // deleting waits until the screen has gone, so it never shows a deleted workout

    init(workout: Workout) {
        self.workout = workout
        _editing = State(initialValue: workout.endedAt != nil)
        _name = State(initialValue: workout.name)
        _notes = State(initialValue: workout.notes)
    }

    private var journal: Journal { Journal(context: context) }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 24) {
                VStack(alignment: .leading, spacing: 6) {
                    TextField("Workout name", text: $name)
                        .font(.title2.bold())
                        .submitLabel(.done)
                        .focused($focus, equals: .name)
                        .modifier(FieldBox())
                        .accessibilityLabel("Workout name")
                    Text(workout.startedAt.day).font(.subheadline).foregroundStyle(Color.muted)
                }

                if workout.entries.isEmpty {
                    Text("Add your first exercise to get going.").foregroundStyle(Color.muted)
                }
                ForEach(workout.sortedEntries, id: \.uid) { entry in
                    EntrySection(entry: entry, editing: editing, unit: unit, focus: $focus,
                                 showHistory: { focus = nil; historyOf = entry.exercise },
                                 addSet: { attempt { try journal.addSet(to: entry) } })
                }

                Button { focus = nil; isAdding = true } label: { Label("Add exercise", systemImage: "plus") }
                    .buttonStyle(.big())

                VStack(alignment: .leading, spacing: 6) {
                    Text("Notes").font(.subheadline.weight(.semibold))
                    TextField("How did it go?", text: $notes, axis: .vertical)
                        .lineLimit(3...)
                        .focused($focus, equals: .notes)
                        .padding(.vertical, 12)
                        .modifier(FieldBox())
                        .accessibilityLabel("Notes")
                }

                if editing {
                    Button("Delete workout") { focus = nil; isDeleting = true }.buttonStyle(.big(.danger))
                    .confirmationDialog("Delete this workout?", isPresented: $isDeleting, titleVisibility: .visible) {
                        Button("Delete workout", role: .destructive) { deleteOnLeaving = true; dismiss() }
                        Button("Cancel", role: .cancel) {}
                    } message: {
                        Text("This can't be undone.")
                    }
                } else {
                    Button("End workout") { focus = nil; isEnding = true }.buttonStyle(.big(.filled))
                    .confirmationDialog(endTitle, isPresented: $isEnding, titleVisibility: .visible) {
                        if workout.filledSets > 0 {
                            Button("End and save") { journal.end(workout); dismiss() }
                        } else {
                            Button("Discard workout", role: .destructive) { deleteOnLeaving = true; dismiss() }
                        }
                        Button("Keep going", role: .cancel) {}
                    } message: {
                        Text(endMessage)
                    }
                }
            }
            .padding(20)
        }
        .background(Color.paper)
        .scrollDismissesKeyboard(.interactively)
        .navigationTitle(editing ? "Edit workout" : "Workout")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar(.hidden, for: .tabBar)
        .toolbar {
            ToolbarItemGroup(placement: .keyboard) {
                if nextBox != nil { Button("Next") { focus = nextBox } }
                Spacer()
                Button("Done") { focus = nil }.fontWeight(.semibold)
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: UITextField.textDidBeginEditingNotification)) { note in
            // Tapping a number selects it, so typing replaces it.
            guard let field = note.object as? UITextField, [.decimalPad, .numberPad].contains(field.keyboardType) else { return }
            DispatchQueue.main.async { field.selectAll(nil) }
        }
        .onChange(of: name) { try? journal.rename(workout, to: name) }
        .onChange(of: notes) {
            if notes.count > Limits.notes { notes = String(notes.prefix(Limits.notes)) }
            journal.saveNotes(notes, for: workout)
        }
        .onChange(of: focus) { old, _ in
            if old == .name { name = workout.name }   // an empty or too long name goes back to the saved one
        }
        .onDisappear(perform: leave)
        .sheet(isPresented: $isAdding) { AddExerciseView(workout: workout) }
        .sheet(item: $historyOf) { HistorySheet(exercise: $0) }
        .alert(problem ?? "", isPresented: Binding(get: { problem != nil }, set: { if !$0 { problem = nil } })) {
            Button("OK", role: .cancel) {}
        }
    }

    private var endTitle: String { "End \(workout.name)?" }

    private var endMessage: String {
        let filled = workout.filledSets, empty = workout.emptySets
        if filled == 0 { return "No sets have reps yet, so there's nothing to save." }
        let saved = "\(filled) \(filled == 1 ? "set" : "sets") will be saved."
        return empty == 0 ? saved : "\(saved) \(empty) \(empty == 1 ? "set has" : "sets have") no reps and will be left out."
    }

    /// The box after this one: weight, reps, then the next set's weight.
    private var nextBox: Box? {
        let boxes = workout.sortedEntries.flatMap(\.sortedSets).flatMap { [Box.weight($0.uid), .reps($0.uid)] }
        guard let focus, let here = boxes.firstIndex(of: focus), here + 1 < boxes.count else { return nil }
        return boxes[here + 1]
    }

    private func attempt(_ change: () throws -> Void) {
        do { try change() } catch { problem = error.localizedDescription }
    }

    private func leave() {
        if deleteOnLeaving {
            journal.delete(workout)
        } else if workout.endedAt != nil {
            journal.removeEmptySets(from: workout)
            journal.save()
        }
    }
}

private struct EntrySection: View {
    let entry: Entry
    let editing: Bool
    let unit: WeightUnit
    var focus: FocusState<Box?>.Binding
    let showHistory: () -> Void
    let addSet: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Rectangle().fill(Color.ink).frame(height: 2)
            HStack {
                Text(entry.name).font(.title3.bold())
                Spacer()
                Button(action: showHistory) {
                    Label("History", systemImage: "clock").font(.subheadline.weight(.semibold)).frame(minHeight: 44)
                }
                .accessibilityLabel("\(entry.name) history")
            }
            HStack(spacing: 10) {
                Text("Set").frame(width: 34)
                Text(unit.rawValue).frame(maxWidth: .infinity)
                Text("Reps").frame(maxWidth: .infinity)
                Color.clear.frame(width: 44, height: 1)
            }
            .font(.subheadline).foregroundStyle(Color.muted).accessibilityHidden(true)

            let sets = entry.sortedSets
            ForEach(sets, id: \.uid) { set in
                SetRow(logged: set, number: (sets.firstIndex { $0 === set } ?? 0) + 1, exercise: entry.name,
                       editing: editing, unit: unit, focus: focus)
            }
            Button(action: addSet) { Label("Add set", systemImage: "plus") }
                .buttonStyle(.big(.soft, height: 52))
                .accessibilityLabel("Add set, \(entry.name)")
        }
    }
}

/// One set. Changes are saved as they are typed. Anything that can't be saved shows why,
/// and goes back to the saved value when the person leaves the box.
private struct SetRow: View {
    let logged: LoggedSet
    let number: Int
    let exercise: String
    let editing: Bool
    let unit: WeightUnit
    var focus: FocusState<Box?>.Binding

    @Environment(\.modelContext) private var context
    @State private var weight: String
    @State private var reps: String
    @State private var problem: String?
    @State private var isDeleting = false

    init(logged: LoggedSet, number: Int, exercise: String, editing: Bool, unit: WeightUnit, focus: FocusState<Box?>.Binding) {
        self.logged = logged
        self.number = number
        self.exercise = exercise
        self.editing = editing
        self.unit = unit
        self.focus = focus
        _weight = State(initialValue: unit.show(logged.weightLb))
        _reps = State(initialValue: logged.reps.map(String.init) ?? "")
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 10) {
                Text("\(number)").font(.body.weight(.semibold)).frame(width: 34)
                box($weight, .weight(logged.uid), label: "weight", keyboard: .decimalPad)
                box($reps, .reps(logged.uid), label: "reps", keyboard: .numberPad)
                Button { isDeleting = true } label: {
                    Image(systemName: "trash").foregroundStyle(Color.muted).frame(width: 44, height: 52)
                }
                .accessibilityLabel("\(exercise), delete set \(number)")
            }
            ProblemText(text: problem)
        }
        .onChange(of: weight) { save() }
        .onChange(of: reps) { save() }
        .onChange(of: unit) { showSaved() }
        .onChange(of: focus.wrappedValue) { old, _ in
            if old == .weight(logged.uid) || old == .reps(logged.uid) { showSaved() }
        }
        .confirmationDialog("Delete this set?", isPresented: $isDeleting, titleVisibility: .visible) {
            Button("Delete set", role: .destructive) {
                focus.wrappedValue = nil
                Journal(context: context).delete(logged)
            }
        }
    }

    private func box(_ text: Binding<String>, _ box: Box, label: String, keyboard: UIKeyboardType) -> some View {
        TextField("–", text: text)
            .keyboardType(keyboard)
            .multilineTextAlignment(.center)
            .font(.body.weight(.semibold))
            .monospacedDigit()
            .focused(focus, equals: box)
            .modifier(FieldBox())
            .accessibilityLabel("\(exercise), set \(number), \(label)")
    }

    private var isGone: Bool { logged.isDeleted || logged.modelContext == nil }

    private func save() {
        guard !isGone else { return }
        do {
            let newWeight = try unit.read(weight, current: logged.weightLb)
            let newReps = try readReps(reps)
            if editing, newReps == nil, logged.reps != nil { throw BadInput("Enter the reps for this set.") }
            problem = nil
            guard newWeight != logged.weightLb || newReps != logged.reps else { return }
            logged.weightLb = newWeight
            logged.reps = newReps
            Journal(context: context).save()
        } catch {
            problem = error.localizedDescription
        }
    }

    private func showSaved() {
        guard !isGone else { return }
        weight = unit.show(logged.weightLb)
        reps = logged.reps.map(String.init) ?? ""
        problem = nil
    }
}

private struct HistorySheet: View {
    let exercise: Exercise
    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            HistoryList(entries: Array(Journal(context: context).history(of: exercise).prefix(20)))
                .navigationTitle(exercise.name)
                .navigationBarTitleDisplayMode(.inline)
                .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        }
        .presentationDetents([.medium, .large])
    }
}

struct HistoryList: View {
    let entries: [Entry]
    var linked = false                                // tapping a line opens that workout
    @AppStorage("weightUnit") private var unit = WeightUnit.lb

    var body: some View {
        List {
            if entries.isEmpty { Text("You haven't done this one yet.").foregroundStyle(Color.muted) }
            ForEach(entries, id: \.uid) { entry in
                if linked, let workout = entry.workout {
                    NavigationLink(value: workout) { line(entry) }
                } else {
                    line(entry)
                }
            }
        }
        .listStyle(.plain)
    }

    private func line(_ entry: Entry) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(summary(entry.filledSets, unit: unit)).font(.body.weight(.semibold))
            Text(entry.workout?.startedAt.day ?? "").font(.subheadline).foregroundStyle(Color.muted)
        }
        .padding(.vertical, 4)
    }
}
