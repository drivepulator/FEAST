import SwiftUI
import Charts

/// A number with its own screen.
enum Metric: Hashable {
    case weight, burn, training, water
    case nutrient(Nutrient)

    var name: String {
        switch self {
        case .weight: return "Weight trend"
        case .burn: return "Your burn"
        case .training: return "Training"
        case .water: return "Water"
        case .nutrient(let n): return n.name
        }
    }

    var unit: String {
        switch self {
        case .weight: return "kg"
        case .burn: return "kcal"
        case .training: return "h"
        case .water: return "L"
        case .nutrient(let n): return n.unit
        }
    }

    var color: Color {
        switch self {
        case .weight: return Theme.accent
        case .burn: return Color(red: 1.0, green: 0.55, blue: 0.38)
        case .training: return Color(red: 0.62, green: 0.55, blue: 1.0)
        case .water: return Theme.water
        case .nutrient(let n):
            switch n {
            case .kcal: return Color(red: 0.42, green: 0.62, blue: 1.0)
            case .protein: return Theme.protein
            case .carbs: return Theme.carbs
            case .fat: return Theme.fat
            case .fiber: return Color(red: 0.45, green: 0.80, blue: 0.50)
            case .sugar: return Color(red: 0.95, green: 0.55, blue: 0.80)
            case .sodium: return Color(red: 0.72, green: 0.58, blue: 0.95)
            }
        }
    }

    /// Drawn as a line (it moves slowly) rather than a bar per day.
    var isLine: Bool { self == .weight || self == .burn }

    func text(_ value: Double, signed: Bool = false) -> String {
        let decimals = self == .weight || self == .training || self == .water ? 1 : 0
        // "-0" reads as a change when there isn't one.
        let v = abs(value) < (decimals == 1 ? 0.05 : 0.5) ? 0 : value
        let body = v.magnitude.formatted(.number.precision(.fractionLength(decimals)))
        return (v < 0 ? "−" : signed && v > 0 ? "+" : "") + body
    }
}

/// Everything Progress draws, worked out once per change instead of in every chart.
struct ProgressData {
    var records: [DayRecord] = []
    var trend: [WeightTrend.Point] = []
    var burn: [ChartPoint] = []
    var findings: [Analysis.Finding] = []

    func points(_ m: Metric) -> [ChartPoint] {
        switch m {
        case .weight: return Analysis.series(trend)
        case .burn: return burn
        case .nutrient(let n): return Analysis.series(n, records)
        case .training: return records.map { ChartPoint(day: $0.day, value: $0.trainingHours) }
        case .water:
            let today = records.last?.day
            return records.filter { $0.water > 0 }.map {
                ChartPoint(day: $0.day, value: $0.water / 1000, target: $0.waterTarget.map { $0 / 1000 }, partial: $0.day == today)
            }
        }
    }
}

enum ProgressRoute: Hashable {
    case metric(Metric)
    case nutrition
}

/// How it's going: what stands out, then a card per number. Every card opens its own screen.
struct ProgressTab: View {
    @EnvironmentObject private var store: Store
    @EnvironmentObject private var nav: AppNav
    @State private var data: ProgressData?
    @State private var path: [ProgressRoute] = Demo.route

    /// What Progress is drawn from. Nothing is worked out while another tab is showing.
    private struct Key: Equatable {
        var showing: Bool
        var day: Date
        var entries: [Entry]
        var water: [WaterEntry]
        var weighIns: [WeighIn]
        var incomplete: Set<Date>
        var profile: Profile?
        var family: FamilyFile?
        var cycles: [Date]
    }

    private var key: Key {
        Key(showing: nav.tab == .progress, day: Calendar.current.startOfDay(for: Date()), entries: store.entries,
            water: store.water, weighIns: store.weighIns, incomplete: store.incompleteDays, profile: store.profile,
            family: store.family, cycles: store.cycleStarts)
    }

    var body: some View {
        NavigationStack(path: $path) {
            ScrollView {
                if let data { dashboard(data) } else { ProgressView().padding(.top, 80).frame(maxWidth: .infinity) }
            }
            .defaultScrollAnchor(Demo.anchor)
            .background(Theme.canvas.ignoresSafeArea())
            .navigationTitle("Progress")
            .familyToolbar()
            .navigationDestination(for: ProgressRoute.self) { r in
                switch r {
                case .metric(let m): MetricView(metric: m, data: data ?? ProgressData())
                case .nutrition: NutritionView(records: data?.records ?? [])
                }
            }
        }
        .task(id: key) { await load() }
    }

    private func load() async {
        guard nav.tab == .progress, let p = store.profile else { return }
        let records = store.records(), trend = store.weightTrend
        let weighIns = store.weighIns, incomplete = store.incompleteDays
        let cycles = p.sex == .female ? store.cycleStarts : []
        let made = await Task.detached(priority: .userInitiated) {
            ProgressData(records: records, trend: trend,
                         burn: Analysis.burn(profile: p, records: records, weighIns: weighIns, incomplete: incomplete, cycleStarts: cycles),
                         findings: Analysis.findings(records: records, trend: trend, profile: p, now: Date()))
        }.value
        guard !Task.isCancelled else { return }
        data = made
    }

    // MARK: Dashboard

    private let columns = [GridItem(.flexible(), spacing: 12), GridItem(.flexible(), spacing: 12)]

    private func dashboard(_ d: ProgressData) -> some View {
        VStack(spacing: 24) {
            if !d.findings.isEmpty { findings(Array(d.findings.prefix(3))) }
            section("Trends") {
                LazyVGrid(columns: columns, spacing: 12) {
                    MetricCard(metric: .weight, data: d)
                    MetricCard(metric: .burn, data: d)
                    MetricCard(metric: .nutrient(.kcal), data: d)
                    MetricCard(metric: .training, data: d)
                }
            }
            section("Nutrition") {
                NutritionCard(records: d.records)
                LazyVGrid(columns: columns, spacing: 12) {
                    MetricCard(metric: .nutrient(.protein), data: d)
                    MetricCard(metric: .nutrient(.carbs), data: d)
                    MetricCard(metric: .nutrient(.fat), data: d)
                    MetricCard(metric: .water, data: d)
                }
            }
            section("Habits") {
                LazyVGrid(columns: columns, spacing: 12) {
                    HabitCard(title: "Food logged", color: Metric.nutrient(.kcal).color, records: d.records, done: \.logged)
                    HabitCard(title: "Weigh-in", color: Metric.weight.color, records: d.records, done: \.weighed)
                }
            }
        }
        .padding(16)
    }

    private func section<C: View>(_ title: String, @ViewBuilder _ content: () -> C) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(title).font(.title3.weight(.bold)).accessibilityAddTraits(.isHeader)
            content()
        }
    }

    private func findings(_ list: [Analysis.Finding]) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            SectionTitle("What stands out")
            ForEach(list) { f in
                HStack(alignment: .top, spacing: 12) {
                    Image(systemName: f.good ? "checkmark.circle.fill" : "exclamationmark.circle.fill")
                        .foregroundStyle(f.good ? Theme.accent : Color.orange)
                        .accessibilityLabel(f.good ? "Good" : "Worth a look")
                    VStack(alignment: .leading, spacing: 2) {
                        Text(f.title).font(.subheadline.weight(.semibold))
                        Text(f.detail).font(.subheadline).foregroundStyle(.secondary)
                    }
                }
                .accessibilityElement(children: .combine)
            }
        }
        .card()
    }
}

// MARK: - Cards

/// A small chart, the number, and a way in.
private struct MetricCard: View {
    let metric: Metric
    let data: ProgressData

    private func daysBack(_ n: Int) -> Date {
        let today = Calendar.current.startOfDay(for: Date())
        return Calendar.current.date(byAdding: .day, value: -n, to: today) ?? today
    }

    /// Lines show a month, because a week of a smoothed line is nearly flat. Food and water show the same
    /// seven full days as the averages above them, and today in a paler bar.
    private var days: Int { metric.isLine ? 30 : metric == .training ? 6 : 7 }
    private var points: [ChartPoint] {
        let start = daysBack(days)
        return data.points(metric).filter { $0.day >= start }
    }

    private var value: String? {
        switch metric {
        case .weight, .burn: return points.last.map { metric.text($0.value) }
        case .training: return points.isEmpty ? nil : metric.text(points.map(\.value).reduce(0, +))
        case .nutrient, .water: return Analysis.average(points).map { metric.text($0) }
        }
    }

    private var caption: String {
        metric.isLine ? "Last 30 days" : metric == .training ? "Last 7 days, total" : "7-day average"
    }

    var body: some View {
        NavigationLink(value: ProgressRoute.metric(metric)) {
            VStack(alignment: .leading, spacing: 8) {
                VStack(alignment: .leading, spacing: 1) {
                    Text(metric.name).font(.subheadline.weight(.semibold))
                    Text(caption).font(.caption2).foregroundStyle(.secondary)
                }
                chart.frame(height: 52)
                Divider()
                HStack(alignment: .firstTextBaseline, spacing: 4) {
                    Text(value ?? "–").font(Theme.number(20))
                    Text(metric.unit).font(.caption).foregroundStyle(.secondary)
                    Spacer(minLength: 0)
                    Image(systemName: "chevron.right").font(.caption.weight(.bold)).foregroundStyle(.secondary)
                }
                .lineLimit(1).minimumScaleFactor(0.7)
            }
            .padding(14)
            .background(Theme.card, in: RoundedRectangle(cornerRadius: Theme.cardRadius, style: .continuous))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(metric.name), \(value.map { "\($0) \(metric.unit)" } ?? "no data yet"), \(caption)")
        .accessibilityAddTraits(.isButton)
    }

    @ViewBuilder private var chart: some View {
        let p = points
        if p.count < (metric.isLine ? 2 : 1) {
            Text(metric == .burn ? "Needs two weeks of food and weigh-ins" : "Nothing yet")
                .font(.caption).foregroundStyle(.secondary).frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if metric.isLine {
            Chart(p) { q in
                LineMark(x: .value("Day", q.day), y: .value(metric.name, q.value))
                    .foregroundStyle(metric.color)
                    .lineStyle(StrokeStyle(lineWidth: 2.5, lineCap: .round))
                    .interpolationMethod(.monotone)
            }
            // At least 1 kg or 200 kcal tall, so a steady line looks steady.
            .chartYScale(domain: MetricChart.domain(p.map(\.value), least: metric == .weight ? 1 : 200))
            .chartXAxis(.hidden).chartYAxis(.hidden)
        } else {
            Chart(p) { q in
                BarMark(x: .value("Day", q.day, unit: .day), y: .value(metric.name, q.value), width: .ratio(0.6))
                    .foregroundStyle(metric.color.opacity(q.partial ? 0.4 : 1))
                    .cornerRadius(3)
            }
            .chartXScale(domain: daysBack(days)...daysBack(-1))
            .chartXAxis(.hidden).chartYAxis(.hidden)
        }
    }
}

/// Thirty squares, one a day, newest at the bottom right.
private struct HabitCard: View {
    let title: String
    let color: Color
    let records: [DayRecord]
    let done: KeyPath<DayRecord, Bool>

    var body: some View {
        let today = Calendar.current.startOfDay(for: Date())
        let hits = Set(records.filter { $0[keyPath: done] }.map(\.day))
        let days = (0..<30).reversed().compactMap { Calendar.current.date(byAdding: .day, value: -$0, to: today) }
        let week = days.suffix(7).filter(hits.contains).count
        VStack(alignment: .leading, spacing: 8) {
            VStack(alignment: .leading, spacing: 1) {
                Text(title).font(.subheadline.weight(.semibold))
                Text("Last 30 days").font(.caption2).foregroundStyle(.secondary)
            }
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 3), count: 10), spacing: 3) {
                ForEach(days, id: \.self) { d in
                    RoundedRectangle(cornerRadius: 3)
                        .fill(hits.contains(d) ? color : Color.primary.opacity(0.1))
                        .aspectRatio(1, contentMode: .fit)
                }
            }
            Divider()
            HStack(alignment: .firstTextBaseline, spacing: 4) {
                Text("\(week)/7").font(Theme.number(20))
                Text("last 7 days").font(.caption).foregroundStyle(.secondary)
            }
        }
        .padding(14)
        .background(Theme.card, in: RoundedRectangle(cornerRadius: Theme.cardRadius, style: .continuous))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(title) on \(hits.intersection(days).count) of the last 30 days, \(week) of the last 7")
    }
}

/// The week's averages against target, opening the full breakdown.
private struct NutritionCard: View {
    let records: [DayRecord]

    var body: some View {
        let week = Analysis.last(7, of: records.dropLast())
        NavigationLink(value: ProgressRoute.nutrition) {
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    Text("Against your targets").font(.subheadline.weight(.semibold))
                    Spacer()
                    Text("7 days to yesterday").font(.caption).foregroundStyle(.secondary)
                    Image(systemName: "chevron.right").font(.caption.weight(.bold)).foregroundStyle(.secondary)
                }
                if Analysis.score(.kcal, week) == nil {
                    Text("Fills in after your first full day of logging.").font(.subheadline).foregroundStyle(.secondary)
                } else {
                    ForEach([Nutrient.kcal, .protein, .carbs, .fat]) { n in
                        if let s = Analysis.score(n, week) { TargetRow(nutrient: n, amount: s.average, target: s.target) }
                    }
                }
            }
            .card()
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

/// "Protein 152 / 165 g" over a bar, with a tick where the target is.
struct TargetRow: View {
    let nutrient: Nutrient
    let amount: Double
    let target: Double?

    private var metric: Metric { .nutrient(nutrient) }
    private var ofTarget: String {
        guard let target else { return " \(nutrient.unit)" }
        return " / \(metric.text(target)) \(nutrient.unit)"
    }

    var body: some View {
        VStack(spacing: 6) {
            HStack(alignment: .firstTextBaseline) {
                Text(nutrient.name).font(.subheadline)
                Spacer()
                HStack(spacing: 0) {
                    Text(metric.text(amount)).font(.subheadline.weight(.bold).monospacedDigit())
                    Text(ofTarget).font(.subheadline.monospacedDigit()).foregroundStyle(.secondary)
                }
                if let target, target > 0 {
                    Text("\(Int((amount / target * 100).rounded())) %")
                        .font(.caption.weight(.semibold).monospacedDigit())
                        .foregroundStyle(nutrient.isHit(amount, target: target) ? Theme.accent : Color.secondary)
                        .frame(width: 48, alignment: .trailing)
                }
            }
            if let target, target > 0 {
                // The target sits at three quarters, so there's room to see how far over you are.
                GeometryReader { g in
                    let tick = g.size.width * 0.75
                    ZStack(alignment: .leading) {
                        Capsule().fill(Color.primary.opacity(0.08)).frame(height: 6)
                        Capsule().fill(metric.color).frame(width: min(g.size.width, tick * amount / target), height: 6)
                        Rectangle().fill(Color.primary).frame(width: 2, height: 12).offset(x: tick - 1)
                    }
                    .frame(height: 12)
                }
                .frame(height: 12)
            }
        }
        .accessibilityElement(children: .combine)
    }
}
