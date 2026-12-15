import SwiftUI
import Charts

/// One number over time: the range you pick, its average and change, and what's behind it.
struct MetricView: View {
    let metric: Metric
    let data: ProgressData

    @EnvironmentObject private var store: Store
    @State private var span: Span = Demo.span
    /// Nil follows the range.
    @State private var chosenBin: Bin?
    @State private var touched: Date? = Demo.touched

    private var bin: Bin { chosenBin ?? .usual(span) }

    /// The range to the end of today. Today isn't over, so a week is seven full days before it (training,
    /// which is planned, counts today).
    private var range: ClosedRange<Date> {
        let cal = Calendar.current
        let today = cal.startOfDay(for: Date())
        let first = data.points(metric).first?.day ?? today
        let asked = span.days.flatMap { cal.date(byAdding: .day, value: metric == .training ? 1 - $0 : -$0, to: today) } ?? first
        // No empty months before your first day, but always at least a week.
        let start = max(asked, min(first, cal.date(byAdding: .day, value: -6, to: today) ?? today))
        return start...(cal.date(byAdding: .day, value: 1, to: today) ?? today)
    }

    var body: some View {
        let range = self.range
        let days = data.points(metric).filter { $0.day >= range.lowerBound }
        let shown = Analysis.binned(days, by: bin)
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                VStack(alignment: .leading, spacing: 14) {
                    header(days, shown, range)
                    if shown.count < (metric.isLine ? 2 : 1) {
                        empty.frame(maxWidth: .infinity).frame(height: 240)
                    } else {
                        MetricChart(metric: metric, points: shown, bin: bin, range: chartRange(shown, range), touched: $touched)
                            .frame(height: 260)
                    }
                    controls
                    Text(note).font(.caption).foregroundStyle(.secondary)
                }
                insights(range)
            }
            .padding(16)
        }
        .defaultScrollAnchor(Demo.anchor)
        .background(Theme.canvas.ignoresSafeArea())
        .navigationTitle(metric.name)
        .navigationBarTitleDisplayMode(.inline)
        .onChange(of: span) { _, _ in chosenBin = nil; touched = nil }
        .onChange(of: chosenBin) { _, _ in touched = nil }
    }

    /// The first and last week or month reach outside the range; make room so their bars aren't cut.
    private func chartRange(_ p: [ChartPoint], _ r: ClosedRange<Date>) -> ClosedRange<Date> {
        let end = p.last.flatMap { Calendar.current.dateInterval(of: bin.component, for: $0.day)?.end } ?? r.upperBound
        return min(p.first?.day ?? r.lowerBound, r.lowerBound)...max(end, r.upperBound)
    }

    // MARK: Header

    private func header(_ days: [ChartPoint], _ shown: [ChartPoint], _ range: ClosedRange<Date>) -> some View {
        // A finger on a bar is inside its day, week or month.
        let p = touched.flatMap { t in shown.last { $0.day <= t } ?? shown.first }
        return VStack(alignment: .leading, spacing: 4) {
            HStack(alignment: .top, spacing: 28) {
                if let p { reading(p) } else { summary(days) }
            }
            Text(p.map { label($0.day) } ?? "\(range.lowerBound.formatted(.dateTime.day().month(.abbreviated).year())) – today")
                .font(.caption).foregroundStyle(.secondary)
        }
    }

    @ViewBuilder private func reading(_ p: ChartPoint) -> some View {
        stat(metric == .weight ? "Trend" : metric == .burn ? "Burn" : bin == .day ? "That day" : "Average a day", metric.text(p.value), metric.unit)
        if let raw = p.raw { stat("Scale", metric.text(raw), metric.unit) }
        if let low = p.low, let high = p.high { stat("Likely between", "\(metric.text(low))–\(metric.text(high))", "") }
        if let target = p.target { stat("Target", metric.text(target), metric.unit) }
    }

    @ViewBuilder private func summary(_ days: [ChartPoint]) -> some View {
        let average = Analysis.average(days)
        switch metric {
        case .weight, .burn:
            stat("Average", average.map { metric.text($0) } ?? "–", metric.unit)
            stat("Change", days.count >= 2 ? metric.text(days[days.count - 1].value - days[0].value, signed: true) : "–", metric.unit)
        case .training:
            stat("Total", metric.text(days.map(\.value).reduce(0, +)), "h")
            stat("A week", average.map { days.count >= 7 ? metric.text($0 * 7) : "–" } ?? "–", "h")
        case .nutrient, .water:
            stat("Average", average.map { metric.text($0) } ?? "–", metric.unit)
            if let average, let target = Analysis.mean(days.filter { !$0.partial }.compactMap(\.target)) {
                stat("Against target", metric.text(average - target, signed: true), metric.unit)
            }
        }
    }

    private func stat(_ title: String, _ value: String, _ unit: String) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(title).font(.caption).foregroundStyle(.secondary)
            HStack(alignment: .firstTextBaseline, spacing: 4) {
                Text(value).font(Theme.number(26)).lineLimit(1).minimumScaleFactor(0.6)
                Text(unit).font(.caption).foregroundStyle(.secondary)
            }
        }
        .accessibilityElement(children: .combine)
    }

    private func label(_ d: Date) -> String {
        switch bin {
        case .day: return d.formatted(.dateTime.weekday(.wide).day().month(.wide))
        case .week: return "Week of \(d.formatted(.dateTime.day().month(.wide)))"
        case .month: return d.formatted(.dateTime.month(.wide).year())
        }
    }

    // MARK: Controls

    private var controls: some View {
        HStack(spacing: 10) {
            Picker("Range", selection: $span) {
                ForEach(Span.allCases) { Text($0.rawValue).tag($0) }
            }
            .pickerStyle(.segmented)
            Menu {
                Picker("Group by", selection: Binding(get: { bin }, set: { chosenBin = $0 })) {
                    ForEach(Bin.allCases) { Text($0.rawValue).tag($0) }
                }
            } label: {
                HStack(spacing: 3) {
                    Text(String(bin.rawValue.prefix(1)))
                    Image(systemName: "chevron.down").font(.caption2.weight(.bold))
                }
                .font(.subheadline.weight(.semibold))
                .padding(.horizontal, 12).frame(height: 32)
                .background(Theme.raised, in: RoundedRectangle(cornerRadius: 8))
            }
            .accessibilityLabel("Group by").accessibilityValue(bin.rawValue)
        }
    }

    private var note: String {
        switch metric {
        case .weight:
            return "Line: your trend, with water and food in the gut smoothed out. Dots: the scale. While you lose or gain, the line runs about a week behind the dots. Touch the chart to read a day."
        case .burn:
            return "Everything you burn in a day, training included, worked out from three weeks of food and weight. It's 95 % likely to be inside the band, as long as everything you ate was logged."
        case .training:
            return "FIGHT and LIFT fill in what you did. Otherwise it's your usual week."
        case .water:
            return "Drinks you logged. White line: the day's target, higher on training days."
        case .nutrient(let n):
            return (n == .sugar || n == .sodium ? "Only from foods that list it, so the real number is higher."
                : "White line: that day's target, which follows your training.")
                + " Pale bars aren't in the average: today, and days you marked as missing something."
        }
    }

    private var empty: some View {
        VStack(spacing: 8) {
            Image(systemName: "chart.xyaxis.line").font(.title).foregroundStyle(.secondary)
            Text(metric == .burn ? "Your burn shows after 14 logged days and 4 weigh-ins across two weeks."
                 : metric == .weight ? "Weigh in on Today at least twice to start the line." : "Nothing logged in this range.")
                .font(.subheadline).foregroundStyle(.secondary).multilineTextAlignment(.center)
        }
        .padding(.horizontal, 24)
    }

    // MARK: What's behind it

    @ViewBuilder private func insights(_ range: ClosedRange<Date>) -> some View {
        switch metric {
        case .weight:
            if let p = store.profile { plan(p) }
            changes
            MoreSection("Weigh-ins", subtitle: "Leave out a water cut", key: "weighins") { WeighInList() }
        case .burn:
            burnNow
            changes
            checkIns
        case .nutrient(let n):
            compare(n, data.records.filter { $0.day >= range.lowerBound })
            contributors(n, range)
        case .training:
            kinds(range)
        case .water:
            EmptyView()
        }
    }

    private func row(_ title: String, _ value: String, tint: Color = .primary) -> some View {
        HStack(alignment: .firstTextBaseline) {
            Text(title).font(.subheadline)
            Spacer()
            Text(value).font(.subheadline.weight(.semibold).monospacedDigit()).foregroundStyle(tint)
        }
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder private var changes: some View {
        let points = data.points(metric)
        let list = Analysis.changes(points)
        if !list.isEmpty {
            VStack(alignment: .leading, spacing: 12) {
                SectionTitle("Change over")
                ForEach(list, id: \.days) { c in
                    HStack {
                        Text("\(c.days) days").font(.subheadline)
                        Spacer()
                        spark(Array(points.suffix(c.days + 1)))
                        Text("\(metric.text(c.change, signed: true)) \(metric.unit)")
                            .font(.subheadline.weight(.semibold).monospacedDigit())
                            .frame(width: 96, alignment: .trailing)
                    }
                }
            }
            .card()
        }
    }

    private func spark(_ p: [ChartPoint]) -> some View {
        Chart(p) { q in
            LineMark(x: .value("Day", q.day), y: .value("Value", q.value)).foregroundStyle(metric.color)
        }
        .chartYScale(domain: MetricChart.domain(p.map(\.value), least: metric == .weight ? 0.5 : 100))
        .chartXAxis(.hidden).chartYAxis(.hidden)
        .frame(width: 70, height: 24)
        .accessibilityHidden(true)
    }

    // Weight

    private func aWeek(_ kg: Double) -> String {
        String(format: "%+.2f kg a week", kg).replacingOccurrences(of: "-", with: "−")
    }

    private func plan(_ p: Profile) -> some View {
        let pace = Analysis.perWeek(data.trend)
        let now = data.trend.last?.trend
        return VStack(alignment: .leading, spacing: 12) {
            SectionTitle("Pace")
            row("Last two weeks", pace.map(aWeek) ?? "Needs 8 days")
            if p.goal != .maintain, let now {
                row("Your plan", aWeek((p.goal == .cut ? -1 : 1) * p.weeklyRate * now))
            }
            if let fight = p.fightDate, let end = Analysis.onFightDay(data.trend, fight: fight, now: Date()) {
                row("On fight day, \(fight.formatted(.dateTime.day().month(.abbreviated)))", String(format: "%.1f kg", end))
                if let want = p.weighInTarget, want > 0 {
                    row("Weigh-in target", String(format: "%.1f kg", want), tint: end - want > 0.3 ? .orange : Theme.accent)
                }
                Text("If the last two weeks' pace holds, before any water cut. The trend's delay is taken out.").font(.caption).foregroundStyle(.secondary)
            }
        }
        .card()
    }

    // Burn

    private var burnNow: some View {
        let estimate = store.estimate()
        let logged = min(data.records.suffix(Adaptive.windowDays + 1).filter(\.counts).count, Adaptive.minLoggedDays)
        return VStack(alignment: .leading, spacing: 12) {
            SectionTitle("How it adds up")
            if let e = estimate {
                row("You ate, on average", metric.text(e.intake) + " kcal")
                row(e.weeklyChange <= 0 ? "From weight you lost" : "Stored as weight you gained",
                    metric.text(e.observedBurn - e.intake, signed: true) + " kcal")
                Divider()
                row("So you burned", "\(metric.text(e.observedBurn)) ± \(metric.text(e.margin)) kcal")
                row("Of that, training", metric.text(e.training) + " kcal")
                row("Outside training", metric.text(e.observedBaseline) + " kcal")
            } else {
                ProgressView(value: Double(logged), total: Double(Adaptive.minLoggedDays)).tint(metric.color)
                Text("\(logged) of \(Adaptive.minLoggedDays) full days logged. Weigh in a few times a week too.")
                    .font(.subheadline).foregroundStyle(.secondary)
            }
            if let p = store.profile {
                Divider()
                row("Your targets use", metric.text(Energy.baseline(p)) + " kcal")
                Text(p.learnedBaseline == nil
                     ? "Outside training, from the formula. The weekly check-in on Today replaces it with your own number."
                     : "Outside training, learned at your check-ins. The formula said \(Int(Energy.formulaBaseline(p))).")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
        .card()
    }

    @ViewBuilder private var checkIns: some View {
        let list = Array(store.checkIns.suffix(8).reversed())
        if !list.isEmpty {
            VStack(alignment: .leading, spacing: 12) {
                SectionTitle("Check-ins")
                ForEach(list) { c in
                    row(c.date.formatted(.dateTime.day().month(.abbreviated)),
                        c.after == c.before ? "Stayed at \(metric.text(c.after))" : "\(metric.text(c.before)) → \(metric.text(c.after)) kcal")
                }
                Text("The number your targets use, outside training.").font(.caption).foregroundStyle(.secondary)
            }
            .card()
        }
    }

    // Food

    @ViewBuilder private func compare(_ n: Nutrient, _ records: [DayRecord]) -> some View {
        if let s = Analysis.score(n, records) {
            VStack(alignment: .leading, spacing: 12) {
                SectionTitle("In this range")
                if s.target != nil { row(n.isMinimum ? "Days you reached it" : "Days within 10 %", "\(s.hit) of \(s.days)") }
                if let days = span.days, let before = Analysis.score(n, Analysis.last(days, of: data.records.dropLast(), back: 1)), before.days >= 3 {
                    row("Against the \(days) days before", "\(metric.text(s.average - before.average, signed: true)) \(n.unit)")
                }
                if let split = Analysis.split(n, records) {
                    Divider()
                    half("Training days", split.training)
                    half("Rest days", split.rest)
                }
            }
            .card()
        }
    }

    private func half(_ title: String, _ s: Analysis.Score) -> some View {
        let target = s.target.map { " / \(metric.text($0))" } ?? ""
        return row("\(title) (\(s.days))", "\(metric.text(s.average))\(target) \(metric.unit)")
    }

    @ViewBuilder private func contributors(_ n: Nutrient, _ range: ClosedRange<Date>) -> some View {
        let list = Analysis.contributors(store.entries.filter { $0.date >= range.lowerBound }, n)
        if !list.isEmpty { ContributorList(nutrient: n, list: list) }
    }

    // Training

    @ViewBuilder private func kinds(_ range: ClosedRange<Date>) -> some View {
        let sessions = data.records.filter { $0.day >= range.lowerBound }.flatMap(\.sessions)
        if !sessions.isEmpty {
            VStack(alignment: .leading, spacing: 12) {
                SectionTitle("By kind")
                ForEach(TrainingSession.Kind.allCases, id: \.self) { k in
                    let s = sessions.filter { $0.kind == k }
                    if !s.isEmpty { row("\(k.name) (\(s.count))", metric.text(s.map(\.minutes).reduce(0, +) / 60) + " h") }
                }
            }
            .card()
        }
    }
}

/// The foods that gave the most of something.
struct ContributorList: View {
    let nutrient: Nutrient
    let list: [Analysis.Contributor]

    var body: some View {
        let metric = Metric.nutrient(nutrient)
        let top = list.first?.share ?? 1
        VStack(alignment: .leading, spacing: 12) {
            SectionTitle("Where it came from")
            ForEach(list) { c in
                VStack(spacing: 5) {
                    HStack(alignment: .firstTextBaseline) {
                        Text(c.name).font(.subheadline).lineLimit(1)
                        if c.times > 1 { Text("×\(c.times)").font(.caption.monospacedDigit()).foregroundStyle(.secondary) }
                        Spacer()
                        Text("\(metric.text(c.amount)) \(nutrient.unit)").font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                        Text("\(Int((c.share * 100).rounded())) %").font(.subheadline.weight(.semibold).monospacedDigit())
                            .frame(width: 48, alignment: .trailing)
                    }
                    GeometryReader { g in
                        Capsule().fill(metric.color).frame(width: max(3, g.size.width * c.share / top))
                    }
                    .frame(height: 4)
                }
                .accessibilityElement(children: .combine)
            }
        }
        .card()
    }
}

// MARK: - Chart

struct MetricChart: View {
    let metric: Metric
    let points: [ChartPoint]
    let bin: Bin
    let range: ClosedRange<Date>
    @Binding var touched: Date?

    var body: some View {
        chart
            .chartXScale(domain: range)
            .chartXSelection(value: $touched)
            .chartXAxis {
                AxisMarks(values: .automatic(desiredCount: 5)) { v in
                    AxisGridLine()
                    // A label too close to the edge would be cut off.
                    if let d = v.as(Date.self), range.upperBound.timeIntervalSince(d) > length * 86_400 * 0.12 {
                        AxisValueLabel(format: dateFormat)
                    }
                }
            }
            .chartYAxis { AxisMarks(position: .trailing, values: .automatic(desiredCount: 4)) }
            .accessibilityLabel("\(metric.name) chart")
    }

    @ViewBuilder private var chart: some View {
        if metric.isLine {
            Chart { line; finger }.chartYScale(domain: Self.domain(values, least: metric == .weight ? 1 : 200))
        } else {
            Chart { bars; finger }
        }
    }

    private var length: Double { range.upperBound.timeIntervalSince(range.lowerBound) / 86_400 }

    private var dateFormat: Date.FormatStyle {
        if length > 200 { return .dateTime.month(.abbreviated) }
        return length > 8 ? .dateTime.day().month(.abbreviated) : .dateTime.weekday(.abbreviated)
    }

    private var values: [Double] { points.flatMap { [$0.value, $0.low, $0.high, $0.raw].compactMap { $0 } } }

    /// Fits the values with a little air, and never shorter than `least`, so noise doesn't look like news.
    static func domain(_ v: [Double], least: Double) -> ClosedRange<Double> {
        guard let lo = v.min(), let hi = v.max() else { return 0...1 }
        let size = max(hi - lo, least) * 1.15, mid = (lo + hi) / 2
        return (mid - size / 2)...(mid + size / 2)
    }

    @ChartContentBuilder private var finger: some ChartContent {
        if let t = touched, let p = points.last(where: { $0.day <= t }) ?? points.first {
            RuleMark(x: .value("Touched", p.day, unit: bin.component))
                .foregroundStyle(Color.primary.opacity(0.35))
                .lineStyle(StrokeStyle(lineWidth: 1))
        }
    }

    @ChartContentBuilder private var line: some ChartContent {
        ForEach(points.filter { $0.low != nil && $0.high != nil }) { p in
            AreaMark(x: .value("Day", p.day, unit: bin.component), yStart: .value("Low", p.low ?? 0), yEnd: .value("High", p.high ?? 0))
                .foregroundStyle(metric.color.opacity(0.18))
                .interpolationMethod(.monotone)
        }
        ForEach(points.filter { $0.raw != nil }) { p in
            PointMark(x: .value("Day", p.day, unit: bin.component), y: .value("Scale", p.raw ?? p.value))
                .foregroundStyle(Color.gray.opacity(0.75))
                .symbolSize(length > 100 ? 8 : 18)
        }
        ForEach(points) { p in
            LineMark(x: .value("Day", p.day, unit: bin.component), y: .value("Value", p.value), series: .value("Line", "value"))
                .foregroundStyle(metric.color)
                .lineStyle(StrokeStyle(lineWidth: 3, lineCap: .round))
                .interpolationMethod(.monotone)
        }
    }

    @ChartContentBuilder private var bars: some ChartContent {
        ForEach(points) { p in
            BarMark(x: .value("Day", p.day, unit: bin.component), y: .value("Value", p.value))
                .foregroundStyle(metric.color.opacity(p.partial ? 0.35 : 1))
                .cornerRadius(2)
        }
        ForEach(points.filter { $0.target != nil }) { p in
            LineMark(x: .value("Day", p.day, unit: bin.component), y: .value("Target", p.target ?? 0), series: .value("Line", "target"))
                .foregroundStyle(Color.primary.opacity(0.85))
                .lineStyle(StrokeStyle(lineWidth: 1.5))
                .interpolationMethod(.stepCenter)
        }
    }
}
