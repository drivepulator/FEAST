import SwiftUI
import Charts

/// How the last two weeks went: calories against target, protein, and the weight trend.
struct ProgressTab: View {
    @EnvironmentObject private var store: Store

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 16) {
                    weightCard
                    caloriesCard
                    proteinCard
                }
                .padding(16)
            }
            .background(Theme.canvas.ignoresSafeArea())
            .navigationTitle("Progress")
            .familyToolbar()
        }
    }

    private struct Day: Identifiable {
        let day: Date
        let eaten: Nutrients
        let target: DayTargets?
        var id: Date { day }
    }

    private var days: [Day] {
        FoodLog.daily(store.entries, days: 14).map { d in Day(day: d.day, eaten: d.total, target: store.targets(on: d.day)) }
    }

    // MARK: Weight

    private var weightCard: some View {
        let recent = store.weighIns.filter { $0.date > Date().addingTimeInterval(-60 * 86_400) }
        let rate = BodyWeight.weeklyRate(store.weighIns)
        return VStack(alignment: .leading, spacing: 12) {
            SectionTitle("Body weight")
            HStack {
                BigNumber(value: BodyWeight.current(store.weighIns).map { String(format: "%.1f", $0) } ?? "–", label: "kg, 7-day average")
                BigNumber(value: rate.map { String(format: "%+.2f %%", $0 * 100) } ?? "–", label: "per week")
            }
            if recent.count >= 2 {
                Chart(recent) { w in
                    PointMark(x: .value("Day", w.date), y: .value("kg", w.kg))
                        .foregroundStyle(Theme.accent.opacity(0.5))
                        .symbolSize(20)
                }
                .chartYScale(domain: .automatic(includesZero: false))
                .frame(height: 150)
            } else {
                Text("Weigh in each morning on Today. Two weeks of readings show the real trend.")
                    .font(.subheadline).foregroundStyle(.secondary)
            }
            if let p = store.profile, p.goal != .maintain, let rate {
                let want = p.goal == .cut ? -p.weeklyRate : p.weeklyRate
                Text(abs(rate - want) < 0.0025 ? "On plan." : (rate * 100 < want * 100 ? "Slower than planned." : "Faster than planned."))
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(abs(rate - want) < 0.0025 ? Color.green : Color.orange)
            }
        }
        .card()
    }

    // MARK: Calories

    private var caloriesCard: some View {
        let d = days
        let logged = d.filter { $0.eaten.kcal > 0 }
        let avg = logged.isEmpty ? 0 : logged.map(\.eaten.kcal).reduce(0, +) / Double(logged.count)
        return VStack(alignment: .leading, spacing: 12) {
            SectionTitle("Calories · last 14 days")
            Chart {
                ForEach(d) { day in
                    BarMark(x: .value("Day", day.day, unit: .day), y: .value("kcal", day.eaten.kcal))
                        .foregroundStyle(Theme.accent)
                    if let t = day.target {
                        RuleMark(xStart: .value("Day", day.day.addingTimeInterval(3600 * 2)),
                                 xEnd: .value("Day", day.day.addingTimeInterval(3600 * 22)),
                                 y: .value("Target", t.kcal))
                            .foregroundStyle(Color.white.opacity(0.7))
                            .lineStyle(StrokeStyle(lineWidth: 2))
                    }
                }
            }
            .chartXAxis { AxisMarks(values: .stride(by: .day, count: 2)) { _ in AxisValueLabel(format: .dateTime.day()) } }
            .frame(height: 170)
            HStack {
                BigNumber(value: logged.isEmpty ? "–" : "\(Int(avg))", label: "average kcal")
                BigNumber(value: "\(logged.count)", label: "days logged")
            }
            Text("Bars: eaten. Lines: that day's target, which follows the training that day.")
                .font(.caption).foregroundStyle(.secondary)
        }
        .card()
    }

    private var proteinCard: some View {
        let d = days.filter { $0.eaten.kcal > 0 }
        let hit = d.filter { day in day.target.map { day.eaten.protein >= $0.protein * 0.9 } ?? false }.count
        return VStack(alignment: .leading, spacing: 8) {
            SectionTitle("Protein")
            Text(d.isEmpty ? "Nothing logged yet." : "Target hit on \(hit) of \(d.count) days logged.")
                .font(.headline)
            Text("Within 10 % of the day's protein counts as hit.").font(.caption).foregroundStyle(.secondary)
        }
        .card()
    }
}
