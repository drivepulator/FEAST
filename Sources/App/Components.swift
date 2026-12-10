import SwiftUI

/// "Protein 82 / 165 g" with a filling bar in the macro's colour.
struct MacroBar: View {
    let name: String
    let eaten: Double
    let target: Double
    let color: Color

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack(alignment: .firstTextBaseline) {
                Text(name).font(.caption.weight(.heavy)).foregroundStyle(color)
                Spacer()
                Text("\(Int(eaten.rounded()))").font(.subheadline.weight(.bold).monospacedDigit())
                + Text(" / \(Int(target.rounded())) g").font(.caption.monospacedDigit()).foregroundStyle(.secondary)
            }
            GeometryReader { g in
                ZStack(alignment: .leading) {
                    Capsule().fill(color.opacity(0.18))
                    Capsule().fill(color)
                        .frame(width: g.size.width * min(1, target > 0 ? eaten / target : 0))
                }
            }
            .frame(height: 8)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(name): \(Int(eaten)) of \(Int(target)) grams")
    }
}

/// Small coloured macro numbers: "31 P · 0 C · 4 F".
struct MacroLine: View {
    let n: Nutrients

    var body: some View {
        HStack(spacing: 8) {
            chip(n.protein, "P", Theme.protein)
            chip(n.carbs, "C", Theme.carbs)
            chip(n.fat, "F", Theme.fat)
        }
        .font(.caption.weight(.semibold).monospacedDigit())
    }

    private func chip(_ v: Double, _ l: String, _ c: Color) -> some View {
        (Text(v.macro) + Text(" \(l)").foregroundColor(c))
    }
}

/// A big number with − and + on either side, like LIFT's set logger. Hold to repeat.
struct ValueStepper: View {
    let label: String
    @Binding var value: Double
    var step: Double = 1
    var range: ClosedRange<Double> = 0...10_000
    var decimals = false

    var body: some View {
        HStack {
            round("minus") { value = max(range.lowerBound, value - step) }
            Spacer()
            VStack(spacing: 0) {
                Text(decimals ? String(format: "%.1f", value) : String(Int(value.rounded())))
                    .font(Theme.number(44))
                    .contentTransition(.numericText())
                Text(label).font(.caption.weight(.semibold)).foregroundStyle(.secondary)
            }
            Spacer()
            round("plus") { value = min(range.upperBound, value + step) }
        }
        .padding(.vertical, 6)
        .padding(.horizontal, 10)
        .background(Theme.card, in: RoundedRectangle(cornerRadius: Theme.cardRadius))
    }

    private func round(_ icon: String, _ action: @escaping () -> Void) -> some View {
        Button {
            withAnimation(.snappy) { action() }
            Feedback.play(.selection)
        } label: {
            Image(systemName: icon).font(.title2.weight(.bold)).frame(width: 56, height: 56)
                .background(Theme.raised, in: Circle())
        }
        .buttonStyle(.plain)
        .buttonRepeatBehavior(.enabled)
        .accessibilityLabel(icon == "plus" ? "More" : "Less")
    }
}

/// A labelled number field for forms ("Protein  12.5 g").
struct NumberField: View {
    let label: String
    @Binding var value: Double?
    var unit = "g"
    var tint: Color = .primary

    @State private var text = ""
    @FocusState private var focused: Bool

    var body: some View {
        HStack {
            Text(label).foregroundStyle(tint)
            Spacer()
            TextField("–", text: $text)
                .keyboardType(.decimalPad)
                .multilineTextAlignment(.trailing)
                .font(.body.monospacedDigit())
                .frame(maxWidth: 110)
                .focused($focused)
                .onChange(of: text) { _, t in value = Double(t.replacingOccurrences(of: ",", with: ".")) }
            Text(unit).foregroundStyle(.secondary).frame(width: 34, alignment: .leading)
        }
        .onAppear { text = value.map { $0.plain } ?? "" }
        .onChange(of: value) { _, v in
            guard !focused else { return }
            text = v.map { $0.plain } ?? ""
        }
    }
}
