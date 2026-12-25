import Foundation

/// Something the person typed needs fixing. The message is shown to them.
struct BadInput: LocalizedError, Equatable {
    let message: String
    init(_ message: String) { self.message = message }
    var errorDescription: String? { message }
}

enum Limits {
    static let name = 60
    static let notes = 2000
    static let weightLb = 2500.0
    static let reps = 1000
    static let sets = 40                              // per exercise
    static let exercises = 40                         // per workout
}

enum WeightUnit: String, CaseIterable, Identifiable {
    case lb, kg
    static let lbPerKg = 2.2046226218

    var id: String { rawValue }
    var label: String { self == .lb ? "Pounds (lb)" : "Kilograms (kg)" }

    /// Pounds as text in this unit: 185, 83.91, or "" for bodyweight.
    func show(_ weightLb: Double?) -> String {
        guard let weightLb else { return "" }
        let weight = self == .kg ? weightLb / Self.lbPerKg : weightLb
        var text = String(format: "%.2f", locale: Locale(identifier: "en_US_POSIX"), weight)
        while text.hasSuffix("0") { text.removeLast() }
        if text.hasSuffix(".") { text.removeLast() }
        return text
    }

    /// What was typed, as pounds. Blank or 0 means bodyweight.
    func read(_ typed: String, current: Double?) throws -> Double? {
        let text = typed.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: ",", with: ".")
        if text == show(current) { return current }   // not changed, so don't round it again
        if text.isEmpty { return nil }
        guard text.allSatisfy({ "0123456789.".contains($0) }), let number = Double(text) else {
            throw BadInput("Weight has to be a number.")
        }
        let weight = self == .kg ? number * Self.lbPerKg : number
        guard weight <= Limits.weightLb else { throw BadInput("That weight looks wrong. Check it and try again.") }
        return weight == 0 ? nil : weight
    }
}

func readReps(_ typed: String) throws -> Int? {
    let text = typed.trimmingCharacters(in: .whitespaces)
    if text.isEmpty { return nil }
    guard text.allSatisfy({ "0123456789".contains($0) }), let reps = Int(text), (1...Limits.reps).contains(reps) else {
        throw BadInput("Reps have to be a whole number from 1 to \(Limits.reps).")
    }
    return reps
}

func cleanName(_ text: String, what: String = "a name") throws -> String {
    let name = text.split(whereSeparator: \.isWhitespace).joined(separator: " ")
    if name.isEmpty { throw BadInput("Enter \(what).") }
    if name.count > Limits.name { throw BadInput("Keep it to \(Limits.name) characters or fewer.") }
    return name
}

/// The short version of some sets: "185 × 8, 8, 6" or "10, 8, 7 reps".
func summary(_ sets: [LoggedSet], unit: WeightUnit) -> String {
    var groups: [(weight: String, reps: [String])] = []
    for set in sets {
        guard let reps = set.reps else { continue }
        let weight = unit.show(set.weightLb)
        if groups.last?.weight == weight {
            groups[groups.count - 1].reps.append(String(reps))
        } else {
            groups.append((weight, [String(reps)]))
        }
    }
    return groups.map { group in
        let reps = group.reps.joined(separator: ", ")
        if !group.weight.isEmpty { return "\(group.weight) × \(reps)" }
        return "\(reps) \(group.reps == ["1"] ? "rep" : "reps")"
    }.joined(separator: " · ")
}

extension Date {
    /// "Thu, Dec 17", with the year if it isn't this year.
    var day: String {
        let style = Date.FormatStyle.dateTime.weekday(.abbreviated).month(.abbreviated).day()
        let thisYear = Calendar.current.isDate(self, equalTo: .now, toGranularity: .year)
        return formatted(thisYear ? style : style.year())
    }

    var month: String { formatted(.dateTime.month(.wide).year()) }
}
