import SwiftUI

struct SettingsView: View {
    @Environment(\.modelContext) private var context
    @AppStorage("weightUnit") private var unit = WeightUnit.lb
    @AppStorage("appearance") private var appearance = Appearance.automatic
    @State private var backup: BackupFile?
    @State private var isSaving = false
    @State private var isOpening = false
    @State private var message: String?

    var body: some View {
        NavigationStack {
            Form {
                Section("Weight units") {
                    Picker("Weight units", selection: $unit) {
                        ForEach(WeightUnit.allCases) { Text($0.label).tag($0) }
                    }
                    .pickerStyle(.segmented)
                }
                Section("Appearance") {
                    Picker("Appearance", selection: $appearance) {
                        ForEach(Appearance.allCases) { Text($0.label).tag($0) }
                    }
                    .pickerStyle(.segmented)
                }
                Section {
                    Button("Back up workouts", systemImage: "square.and.arrow.up", action: makeBackup)
                    Button("Bring in workouts", systemImage: "square.and.arrow.down") { isOpening = true }
                } header: {
                    Text("Your workouts")
                } footer: {
                    Text("Workouts are kept only on this iPhone, and deleting the app deletes them. A backup is a file with every finished workout. You can bring in a backup, or the file from \"Download my workouts\" on the Gym Journal website. Workouts you already have are skipped.")
                }
            }
            .navigationTitle("Settings")
            .fileExporter(isPresented: $isSaving, document: backup, contentType: .json, defaultFilename: "gym-journal") { result in
                switch result {
                case .success: message = "Backup saved."
                case .failure(let error): message = error.localizedDescription
                }
            }
            .fileImporter(isPresented: $isOpening, allowedContentTypes: [.json]) { result in
                do { message = try bringIn(result.get()) } catch { message = error.localizedDescription }
            }
            .alert(message ?? "", isPresented: Binding(get: { message != nil }, set: { if !$0 { message = nil } })) {
                Button("OK", role: .cancel) {}
            }
        }
    }

    private func makeBackup() {
        do {
            backup = BackupFile(data: try Journal(context: context).makeBackup())
            isSaving = true
        } catch {
            message = error.localizedDescription
        }
    }

    private func bringIn(_ file: URL) throws -> String {
        let allowed = file.startAccessingSecurityScopedResource()
        defer { if allowed { file.stopAccessingSecurityScopedResource() } }
        let result = try Journal(context: context).bringIn(Data(contentsOf: file))
        let added = "\(result.added) \(result.added == 1 ? "workout" : "workouts") added."
        return result.skipped == 0 ? added : "\(added) \(result.skipped) already here."
    }
}
