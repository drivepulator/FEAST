import SwiftUI

/// Everything you eat against its target, for today or a range. Tap one to see which foods it came from.
struct NutritionView: View {
    let records: [DayRecord]

    @EnvironmentObject private var store: Store
    @State private var period: Period = .week
    @State private var open: Nutrient? = Demo.openNutrient

    private enum Period: String, CaseIterable, Identifiable {
        case today = "Today", week = "1W", month = "1M", quarter = "3M"
        var id: String { rawValue }
        var days: Int { self == .today ? 1 : self == .week ? 7 : self == .month ? 30 : 90 }
    }

    /// Today on its own, or the days before it.
    private var shown: [DayRecord] {
        period == .today ? Array(records.suffix(1)) : Analysis.last(period.days, of: records.dropLast())
    }

    private func numbers(_ n: Nutrient) -> (amount: Double, target: Double?)? {
        if period == .today {
            guard let d = records.last else { return nil }
            return (n.amount(d.eaten), n.target(d.target))
        }
        return Analysis.score(n, shown).map { ($0.average, $0.target) }
    }

    /// Food from the same days the averages use.
    private var entries: [Entry] {
        let days = Set(shown.filter { period == .today || $0.counts }.map(\.day))
        return store.entries.filter { days.contains(Calendar.current.startOfDay(for: $0.date)) }
    }

    var body: some View {
        let counted = shown.filter(\.counts).count
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                Picker("Period", selection: $period) {
                    ForEach(Period.allCases) { Text($0.rawValue).tag($0) }
                }
                .pickerStyle(.segmented)
                Text(period == .today ? "So far today" : counted == 0 ? "No full days logged in this range yet."
                     : "Average of \(counted) full \(counted == 1 ? "day" : "days") of logging")
                    .font(.subheadline).foregroundStyle(.secondary)
                if period == .today || counted > 0 {
                    group("Energy and macros", [.kcal, .protein, .carbs, .fat])
                    group("Also", [.fiber, .sugar, .sodium])
                    Text("Fibre, sugar and sodium come only from foods that list them, so the real numbers are higher.")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
            .padding(16)
        }
        .defaultScrollAnchor(Demo.anchor)
        .background(Theme.canvas.ignoresSafeArea())
        .navigationTitle("Nutrition")
        .navigationBarTitleDisplayMode(.inline)
    }

    private func group(_ title: String, _ list: [Nutrient]) -> some View {
        VStack(alignment: .leading, spacing: 16) {
            SectionTitle(title)
            ForEach(list) { n in
                if let v = numbers(n), v.amount == 0, [.fiber, .sugar, .sodium].contains(n) {
                    HStack {
                        Text(n.name)
                        Spacer()
                        Text("No food here lists it").foregroundStyle(.secondary)
                    }
                    .font(.subheadline)
                } else if let v = numbers(n) {
                    Button {
                        withAnimation(.snappy) { open = open == n ? nil : n }
                    } label: {
                        TargetRow(nutrient: n, amount: v.amount, target: v.target).contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityHint(open == n ? "Hides the foods" : "Shows the foods it came from")
                    if open == n { foods(n) }
                }
            }
        }
        .card()
    }

    private func foods(_ n: Nutrient) -> some View {
        let list = Analysis.contributors(entries, n, limit: 5)
        return VStack(alignment: .leading, spacing: 8) {
            if list.isEmpty { Text("No food here lists it.").font(.caption).foregroundStyle(.secondary) }
            ForEach(list) { c in
                HStack(alignment: .firstTextBaseline) {
                    Text(c.name).lineLimit(1)
                    if c.times > 1 { Text("×\(c.times)").foregroundStyle(.secondary) }
                    Spacer()
                    Text("\(Int((c.share * 100).rounded())) %").fontWeight(.semibold).monospacedDigit()
                }
                .font(.caption)
            }
            NavigationLink(value: ProgressRoute.metric(.nutrient(n))) {
                Label("See \(n.name.lowercased()) over time", systemImage: "chart.bar.fill").font(.caption.weight(.semibold))
            }
            .tint(Theme.accent)
        }
        .padding(12)
        .background(Theme.raised, in: RoundedRectangle(cornerRadius: 12))
    }
}
