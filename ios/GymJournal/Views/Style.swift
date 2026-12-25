import SwiftUI

// White and charcoal, like the website. Main controls are at least 52 points tall so they are easy to tap.

extension Color {
    static let ink = Color(light: 0x1F1F1F, dark: 0xF3F3F1)
    static let paper = Color(light: 0xFFFFFF, dark: 0x161616)
    static let soft = Color(light: 0xF5F5F4, dark: 0x222221)
    static let line = Color(light: 0xDEDEDB, dark: 0x3B3B39)
    static let muted = Color(light: 0x636363, dark: 0xADADA9)
    static let danger = Color(light: 0xB3261E, dark: 0xFF9A90)

    private init(light: UInt32, dark: UInt32) {
        self.init(uiColor: UIColor { traits in
            let hex = traits.userInterfaceStyle == .dark ? dark : light
            return UIColor(red: CGFloat(hex >> 16 & 0xFF) / 255, green: CGFloat(hex >> 8 & 0xFF) / 255,
                           blue: CGFloat(hex & 0xFF) / 255, alpha: 1)
        })
    }
}

struct BigButton: ButtonStyle {
    enum Kind { case filled, outlined, soft, danger }
    var kind = Kind.outlined
    var height: CGFloat = 56

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.body.weight(.semibold))
            .multilineTextAlignment(.center)
            .frame(maxWidth: .infinity, minHeight: height)
            .padding(.horizontal, 12)
            .foregroundStyle(kind == .filled ? Color.paper : kind == .danger ? .danger : .ink)
            .background(kind == .filled ? Color.ink : kind == .soft ? .soft : .clear, in: shape)
            .overlay {
                if kind == .outlined || kind == .danger {
                    shape.strokeBorder(kind == .danger ? Color.danger : .ink, lineWidth: 1.5)
                }
            }
            .contentShape(shape)
            .opacity(configuration.isPressed ? 0.6 : 1)
    }

    private var shape: RoundedRectangle { RoundedRectangle(cornerRadius: 8) }
}

extension ButtonStyle where Self == BigButton {
    static func big(_ kind: BigButton.Kind = .outlined, height: CGFloat = 56) -> BigButton { BigButton(kind: kind, height: height) }
}

struct FieldBox: ViewModifier {
    func body(content: Content) -> some View {
        content
            .padding(.horizontal, 12)
            .frame(minHeight: 52)
            .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(Color.line, lineWidth: 1.5))
    }
}

struct ProblemText: View {
    let text: String?
    var body: some View {
        if let text { Text(text).font(.subheadline).foregroundStyle(Color.danger) }
    }
}

/// A finished workout in a list: its name, day and condensed sets.
struct WorkoutCard: View {
    let workout: Workout
    @AppStorage("weightUnit") private var unit = WeightUnit.lb

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack(alignment: .firstTextBaseline) {
                Text(workout.name).font(.headline)
                Spacer(minLength: 12)
                Text(workout.startedAt.day).font(.subheadline).foregroundStyle(Color.muted).layoutPriority(1)
            }
            let entries = workout.sortedEntries.filter { !$0.filledSets.isEmpty }
            ForEach(entries, id: \.uid) { entry in
                HStack(alignment: .firstTextBaseline) {
                    Text(entry.name)
                    Spacer(minLength: 12)
                    Text(summary(entry.filledSets, unit: unit))
                        .foregroundStyle(Color.muted).monospacedDigit().multilineTextAlignment(.trailing)
                }
                .font(.subheadline)
            }
            if entries.isEmpty { Text("No sets").font(.subheadline).foregroundStyle(Color.muted) }
            if !workout.notes.isEmpty {
                Text(workout.notes).font(.subheadline).italic().foregroundStyle(Color.muted).lineLimit(2)
            }
        }
        .foregroundStyle(Color.ink)
        .multilineTextAlignment(.leading)
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.soft, in: RoundedRectangle(cornerRadius: 10))
        .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(Color.line))
        .accessibilityElement(children: .combine)
    }
}
