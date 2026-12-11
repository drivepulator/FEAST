import SwiftUI
import Charts

/// How it's going: the weight trend, what you really burn, and the last two weeks of eating.
/// The big charts and the weigh-in list are folded away under "More".
struct ProgressTab: View {
    @EnvironmentObject private var store: Store

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 16) {
                    weightCard
                    burnCard
                    caloriesCard
                    proteinCard
                    MoreSection("More charts", subtitle: "Weight, burn, macros, training, fibre, sodium, water", key: "charts") {
                        BigCharts()
                    }
                    MoreSection("Weigh-ins", subtitle: "Leave out a water cut", key: "weighins") {
                        WeighInList()
                    }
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
        let cutoff = Date().addingTimeInterval(-60 * 86_400)
        let points = store.weightTrend.filter { $0.day >= cutoff }
        let perWeek = ProgressMath.trendPerWeek(store.weightTrend)
        return VStack(alignment: .leading, spacing: 12) {
            SectionTitle("Body weight")
            HStack {
                BigNumber(value: points.last.map { String(format: "%.1f", $0.trend) } ?? "–", label: "kg, trend")
                BigNumber(value: perWeek.map { String(format: "%+.2f kg", $0) } ?? "–", label: "per week")
            }
            if points.filter({ $0.raw != nil }).count >= 2 {
                WeightChart(points: points, height: 150)
            } else {
                Text("Weigh in each morning on Today. Two weeks of readings show the real trend.")
                    .font(.subheadline).foregroundStyle(.secondary)
            }
            if let p = store.profile, p.goal != .maintain, let perWeek, let now = points.last?.trend {
                let rate = perWeek / now
                let want = p.goal == .cut ? -p.weeklyRate : p.weeklyRate
                let onPlan = abs(rate - want) < 0.0025
                Text(onPlan ? "On plan." : (rate < want ? "Slower than planned." : "Faster than planned."))
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(onPlan ? Color.green : Color.orange)
            }
            Text("Line: your trend, which smooths out water and food in the gut. Dots: the scale.")
                .font(.caption).foregroundStyle(.secondary)
        }
        .card()
    }

    // MARK: Burn

    private var burnCard: some View {
        let formula = store.profile.map { Energy.formulaBaseline($0) } ?? 0
        let learned = store.profile?.learnedBaseline
        let estimate = store.estimate()
        let logged = min(ProgressMath.loggedDays(store.entries, incomplete: store.incompleteDays, days: Adaptive.windowDays),
                         Adaptive.minLoggedDays)
        return VStack(alignment: .leading, spacing: 10) {
            SectionTitle("Your burn")
            HStack {
                BigNumber(value: "\(Int(learned ?? formula))", label: learned == nil ? "kcal a day, formula" : "kcal a day, learned")
                BigNumber(value: estimate.map { "\(Int($0.observedBaseline))" } ?? "–", label: "your log says")
            }
            if estimate == nil {
                ProgressView(value: Double(logged), total: Double(Adaptive.minLoggedDays))
                    .tint(Theme.accent)
                Text("Learning: \(logged) of \(Adaptive.minLoggedDays) days logged. Log everything you eat and weigh in a few times a week. After two weeks FEAST checks in once a week.")
                    .font(.subheadline).foregroundStyle(.secondary)
            } else {
                Text("Outside training. Each day's sessions are added on top.")
                    .font(.subheadline).foregroundStyle(.secondary)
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

// MARK: - Helpers

enum ProgressMath {
    /// Trend change over the last 14 days, in kg a week.
    static func trendPerWeek(_ points: [WeightTrend.Point]) -> Double? {
        guard let last = points.last, points.count >= 8 else { return nil }
        let back = points[max(0, points.count - 15)]
        let days = last.day.timeIntervalSince(back.day) / 86_400
        return days >= 7 ? (last.trend - back.trend) / days * 7 : nil
    }

    /// Days among the last `days` (up to yesterday) with food logged and not marked incomplete.
    static func loggedDays(_ entries: [Entry], incomplete: Set<Date>, days: Int, now: Date = Date()) -> Int {
        let cal = Calendar.current
        let today = cal.startOfDay(for: now)
        return (1...days).filter { back in
            guard let d = cal.date(byAdding: .day, value: -back, to: today), !incomplete.contains(d) else { return false }
            return FoodLog.totals(FoodLog.day(entries, d)).kcal > 0
        }.count
    }
}

/// Trend line over the scale's dots.
private struct WeightChart: View {
    let points: [WeightTrend.Point]
    let height: CGFloat

    var body: some View {
        Chart {
            ForEach(points) { p in
                LineMark(x: .value("Day", p.day), y: .value("Trend", p.trend))
                    .foregroundStyle(Theme.accent)
                    .lineStyle(StrokeStyle(lineWidth: 3))
                    .interpolationMethod(.monotone)
            }
            ForEach(points.filter { $0.raw != nil }) { p in
                PointMark(x: .value("Day", p.day), y: .value("Scale", p.raw ?? p.trend))
                    .foregroundStyle(Color.gray.opacity(0.7))
                    .symbolSize(18)
            }
        }
        .chartYScale(domain: .automatic(includesZero: false))
        .frame(height: height)
    }
}

// MARK: - Big charts

private struct BigCharts: View {
    @EnvironmentObject private var store: Store

    struct Day: Identifiable {
        let day: Date
        let eaten: Nutrients
        let target: DayTargets?
        let water: Double
        let waterTarget: Double?
        var id: Date { day }
        var logged: Bool { eaten.kcal > 0 }
    }

    private var month: [Day] {
        FoodLog.daily(store.entries, days: 30).map { d in
            Day(day: d.day, eaten: d.total, target: store.targets(on: d.day),
                water: store.water(on: d.day), waterTarget: store.waterTarget(on: d.day))
        }
    }

    var body: some View {
        let m = month
        VStack(spacing: 16) {
            weight
            burn
            calories(m)
            macros(m)
            protein(m)
            training
            fibre(m)
            sodium(m)
            water(Array(m.suffix(14)))
        }
    }

    private func panel<C: View>(_ title: String, _ note: String, @ViewBuilder _ chart: () -> C) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            SectionTitle(title)
            chart()
            Text(note).font(.caption).foregroundStyle(.secondary)
        }
        .card()
    }

    @AxisContentBuilder
    private func weekAxis() -> some AxisContent {
        AxisMarks(values: .stride(by: .day, count: 7)) { _ in
            AxisGridLine()
            AxisValueLabel(format: .dateTime.day().month(.abbreviated))
        }
    }

    // Weight, 90 days.
    private var weight: some View {
        let cutoff = Date().addingTimeInterval(-90 * 86_400)
        let points = store.weightTrend.filter { $0.day >= cutoff }
        return panel("Weight · 90 days", "Trend line and scale readings. Fight week and readings you left out don't count.") {
            if points.count >= 2 { WeightChart(points: points, height: 260) } else { empty }
        }
    }

    // What the check-ins found.
    private var burn: some View {
        let c = store.checkIns
        let formula = store.profile.map { Energy.formulaBaseline($0) }
        return panel("Your burn · check-ins", "Dots: what your log and weight said you burn outside training. Line: the number FEAST used after each check-in. Dashed: the formula.") {
            if c.isEmpty {
                Text("The first check-in comes after two weeks of logging.").font(.subheadline).foregroundStyle(.secondary)
            } else {
                Chart {
                    ForEach(c) { k in
                        LineMark(x: .value("Date", k.date), y: .value("kcal", k.after))
                            .foregroundStyle(Theme.accent)
                            .lineStyle(StrokeStyle(lineWidth: 3))
                        PointMark(x: .value("Date", k.date), y: .value("kcal", k.observed))
                            .foregroundStyle(Color.orange)
                    }
                    if let formula {
                        RuleMark(y: .value("Formula", formula))
                            .foregroundStyle(Color.gray)
                            .lineStyle(StrokeStyle(lineWidth: 1, dash: [4, 4]))
                    }
                }
                .chartYScale(domain: .automatic(includesZero: false))
                .frame(height: 220)
            }
        }
    }

    private func calories(_ m: [Day]) -> some View {
        let targets = m.filter { $0.target != nil }
        return panel("Calories · 30 days", "Bars: eaten. Line: the day's target.") {
            Chart {
                ForEach(m) { d in
                    BarMark(x: .value("Day", d.day, unit: .day), y: .value("kcal", d.eaten.kcal))
                        .foregroundStyle(Theme.accent)
                }
                ForEach(targets) { d in
                    LineMark(x: .value("Day", d.day, unit: .day), y: .value("Target", d.target?.kcal ?? 0))
                        .foregroundStyle(Color.white.opacity(0.8))
                        .interpolationMethod(.stepCenter)
                }
            }
            .chartXAxis { weekAxis() }
            .frame(height: 240)
        }
    }

    private struct MacroBar: Identifiable {
        let day: Date
        let macro: String
        let kcal: Double
        var id: String { "\(day.timeIntervalSince1970)\(macro)" }
    }

    private func macros(_ m: [Day]) -> some View {
        let bars: [MacroBar] = m.flatMap { d in
            [MacroBar(day: d.day, macro: "Protein", kcal: d.eaten.protein * 4),
             MacroBar(day: d.day, macro: "Carbs", kcal: d.eaten.carbs * 4),
             MacroBar(day: d.day, macro: "Fat", kcal: d.eaten.fat * 9)]
        }
        return panel("Macros · 30 days", "Calories from each macro, per day.") {
            Chart(bars) { b in
                BarMark(x: .value("Day", b.day, unit: .day), y: .value("kcal", b.kcal))
                    .foregroundStyle(by: .value("Macro", b.macro))
            }
            .chartForegroundStyleScale(["Protein": Color.red, "Carbs": Color.blue, "Fat": Color.yellow])
            .chartXAxis { weekAxis() }
            .frame(height: 240)
        }
    }

    private func protein(_ m: [Day]) -> some View {
        let targets = m.filter { $0.target != nil }
        return panel("Protein · 30 days", "Bars: eaten. Line: the day's target.") {
            Chart {
                ForEach(m) { d in
                    BarMark(x: .value("Day", d.day, unit: .day), y: .value("g", d.eaten.protein))
                        .foregroundStyle(Color.red.opacity(0.8))
                }
                ForEach(targets) { d in
                    LineMark(x: .value("Day", d.day, unit: .day), y: .value("Target", d.target?.protein ?? 0))
                        .foregroundStyle(Color.white.opacity(0.8))
                        .interpolationMethod(.stepCenter)
                }
            }
            .chartXAxis { weekAxis() }
            .frame(height: 220)
        }
    }

    private struct TrainingBar: Identifiable {
        let week: Date
        let kind: String
        let hours: Double
        var id: String { "\(week.timeIntervalSince1970)\(kind)" }
    }

    private var trainingBars: [TrainingBar] {
        let cal = Calendar.current
        let today = cal.startOfDay(for: Date())
        var hours: [Date: [String: Double]] = [:]
        for back in 0..<56 {
            guard let day = cal.date(byAdding: .day, value: -back, to: today),
                  let week = cal.dateInterval(of: .weekOfYear, for: day)?.start else { continue }
            for s in store.training(on: day) {
                hours[week, default: [:]][s.kind.name, default: 0] += s.minutes / 60
            }
        }
        var out: [TrainingBar] = []
        for (week, kinds) in hours {
            for (kind, h) in kinds { out.append(TrainingBar(week: week, kind: kind, hours: h)) }
        }
        return out.sorted { ($0.week, $0.kind) < ($1.week, $1.kind) }
    }

    // Hours a week by kind, last 8 weeks.
    private var training: some View {
        let bars = trainingBars
        return panel("Training · 8 weeks", "Hours a week. FIGHT and LIFT fill in what you actually did.") {
            if bars.isEmpty { empty } else {
                Chart(bars) { b in
                    BarMark(x: .value("Week", b.week, unit: .weekOfYear), y: .value("Hours", b.hours))
                        .foregroundStyle(by: .value("Kind", b.kind))
                }
                .frame(height: 220)
            }
        }
    }

    private func fibre(_ m: [Day]) -> some View {
        let logged = m.filter(\.logged)
        let targets = m.filter { $0.target != nil }
        return panel("Fibre · 30 days", "Line: 14 g per 1,000 kcal of the day's target. Keep the meal before training low in fibre.") {
            Chart {
                ForEach(logged) { d in
                    BarMark(x: .value("Day", d.day, unit: .day), y: .value("g", d.eaten.fiber ?? 0))
                        .foregroundStyle(Color.green.opacity(0.8))
                }
                ForEach(targets) { d in
                    LineMark(x: .value("Day", d.day, unit: .day), y: .value("Target", Targets.fibre(kcal: d.target?.kcal ?? 0)))
                        .foregroundStyle(Color.white.opacity(0.8))
                        .interpolationMethod(.stepCenter)
                }
            }
            .chartXAxis { weekAxis() }
            .frame(height: 200)
        }
    }

    private func sodium(_ m: [Day]) -> some View {
        let logged = m.filter(\.logged)
        return panel("Sodium · 30 days", "Milligrams, from foods whose label lists it. Heavy sweaters need more on training days.") {
            Chart(logged) { d in
                BarMark(x: .value("Day", d.day, unit: .day), y: .value("mg", d.eaten.sodium ?? 0))
                    .foregroundStyle(Color.purple.opacity(0.8))
            }
            .chartXAxis { weekAxis() }
            .frame(height: 200)
        }
    }

    private func water(_ m: [Day]) -> some View {
        let targets = m.filter { $0.waterTarget != nil }
        return panel("Water · 14 days", "Bars: drinks logged. Line: the day's target, more on training days.") {
            Chart {
                ForEach(m) { d in
                    BarMark(x: .value("Day", d.day, unit: .day), y: .value("L", d.water / 1000))
                        .foregroundStyle(Color.cyan)
                }
                ForEach(targets) { d in
                    LineMark(x: .value("Day", d.day, unit: .day), y: .value("Target", (d.waterTarget ?? 0) / 1000))
                        .foregroundStyle(Color.white.opacity(0.8))
                        .interpolationMethod(.stepCenter)
                }
            }
            .chartXAxis { AxisMarks(values: .stride(by: .day, count: 2)) { _ in AxisValueLabel(format: .dateTime.day()) } }
            .frame(height: 200)
        }
    }

    private var empty: some View {
        Text("Not enough data yet.").font(.subheadline).foregroundStyle(.secondary)
    }
}

// MARK: - Weigh-ins

/// Every recent reading, newest first, with a switch to leave one out of the trend (a water cut, a
/// reading after a very salty day).
private struct WeighInList: View {
    @EnvironmentObject private var store: Store

    private func inFightWeek(_ w: WeighIn) -> Bool {
        var plain = w
        plain.skip = nil
        return WeightTrend.counted([plain], fightDate: store.profile?.fightDate).isEmpty
    }

    var body: some View {
        let recent = Array(store.weighIns.sorted { $0.date > $1.date }.prefix(60))
        VStack(alignment: .leading, spacing: 0) {
            if recent.isEmpty {
                Text("No weigh-ins yet.").font(.subheadline).foregroundStyle(.secondary).padding(.vertical, 8)
            }
            ForEach(recent) { w in
                row(w, fightWeek: inFightWeek(w))
                Divider()
            }
            Text("Switch off a reading taken during a water cut or after a very salty day, so it doesn't move your trend. Fight week is left out on its own.")
                .font(.caption).foregroundStyle(.secondary).padding(.top, 8)
        }
        .card()
    }

    private func row(_ w: WeighIn, fightWeek: Bool) -> some View {
        HStack {
            VStack(alignment: .leading, spacing: 2) {
                Text(String(format: "%.1f kg", w.kg)).font(.body.monospacedDigit())
                    .strikethrough(w.skip == true || fightWeek)
                Text(w.date.formatted(date: .abbreviated, time: .shortened) + " · " + w.source.label + (fightWeek ? " · fight week" : ""))
                    .font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
            Toggle("Count this reading", isOn: Binding(get: { w.skip != true }, set: { store.setSkip(w, !$0) }))
                .labelsHidden()
                .tint(Theme.accent)
                .disabled(fightWeek)
        }
        .padding(.vertical, 8)
    }
}
