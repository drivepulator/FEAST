import SwiftUI

/// First run: a few taps, everything pre-filled. Same steps and look as FIGHT and LIFT.
struct OnboardingView: View {
    @EnvironmentObject private var store: Store
    @State private var step = 0
    @State private var p = Profile()
    @State private var liftWeek: [WeeklySession] = []

    private let steps = 6

    var body: some View {
        VStack(spacing: 0) {
            ProgressView(value: Double(step), total: Double(steps - 1))
                .tint(Theme.accent)
                .padding(.horizontal, 20)
                .padding(.top, 12)
                .opacity(step == 0 ? 0 : 1)
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    switch step {
                    case 0: welcome
                    case 1: body1
                    case 2: lifestyle
                    case 3: training
                    case 4: goal
                    default: done
                    }
                }
                .padding(20)
            }
            VStack(spacing: 8) {
                Button(step == steps - 1 ? "Start" : "Next") { next() }
                    .buttonStyle(PrimaryButtonStyle())
                if step > 0 {
                    Button("Back") { withAnimation { step -= 1 } }
                        .font(.subheadline.weight(.semibold)).frame(minHeight: 44)
                }
            }
            .padding(20)
        }
        .background(Theme.canvas.ignoresSafeArea())
        .onAppear {
            // Pre-fill from FIGHT or LIFT when they've shared a weigh-in.
            let file = FamilyLinkIO.read()
            if let w = FamilyLink.weighIns(file).max(by: { $0.date < $1.date }) { p.bodyWeight = w.kg }
            liftWeek = Schedule.week(fromUpcoming: file?.apps[FamilyLink.lift]?.upcoming ?? [])
            if p.schedule == nil, !liftWeek.isEmpty { p.schedule = liftWeek }
        }
    }

    private func next() {
        Feedback.play(.selection)
        if step < steps - 1 { withAnimation { step += 1 }; return }
        p.createdAt = Date()
        store.saveProfile(p)
        store.addWeighIns([WeighIn(date: Date(), kg: p.bodyWeight, source: .manual)])
        store.syncFamily()
        Feedback.play(.celebrate)
    }

    private var welcome: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("FEAST").font(.system(size: 44, weight: .black, design: .rounded)).foregroundStyle(Theme.accent)
            Text("Food that follows your training.").font(.title.weight(.bold))
            Text("Tell FEAST when you train and it plans every day's calories, carbs and meal times around it: what to eat before, during and after each session. Sessions in FIGHT and LIFT keep it up to date.")
                .foregroundStyle(.secondary)
            VStack(alignment: .leading, spacing: 10) {
                Label("Scan any barcode, or photograph the label", systemImage: "barcode.viewfinder")
                Label("Search in English or Hebrew", systemImage: "magnifyingglass")
                Label("Your day hour by hour", systemImage: "clock")
                Label("No account. Your data stays on this phone.", systemImage: "lock.fill")
            }
            .font(.subheadline)
            .card()
            TextField("Your name", text: $p.name)
                .textContentType(.givenName)
                .padding(14)
                .background(Theme.card, in: RoundedRectangle(cornerRadius: FamilyTheme.controlRadius))
        }
    }

    private var body1: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Your body").font(.largeTitle.weight(.bold))
            Text("For your resting burn (Mifflin–St Jeor).").foregroundStyle(.secondary)
            HStack(spacing: 10) {
                ForEach(Sex.allCases) { s in
                    ChoiceRow(title: s.name, selected: p.sex == s) { p.sex = s }
                }
            }
            ValueStepper(label: "kg", value: $p.bodyWeight, step: 0.5, range: 35...200, decimals: true)
            ValueStepper(label: "cm tall", value: $p.heightCm, step: 1, range: 130...220)
            ValueStepper(label: "years old", value: Binding(get: { Double(p.age) }, set: { p.age = Int($0) }), step: 1, range: 14...80)
        }
    }

    private var lifestyle: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Outside training").font(.largeTitle.weight(.bold))
            Text("Training comes next. This is the rest of your day.").foregroundStyle(.secondary)
            ForEach(Lifestyle.allCases) { l in
                ChoiceRow(title: l.name, detail: l.detail, selected: p.lifestyle == l) { p.lifestyle = l }
            }
        }
    }

    private var training: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Your training week").font(.largeTitle.weight(.bold))
            Text(liftWeek.isEmpty ? "Every class, sparring session, lift and run, with its time. Tap + on a day; you can add the same session to several days at once."
                 : "Copied from LIFT. Check it, and add anything LIFT doesn't know about.")
                .foregroundStyle(.secondary)
            TrainingWeekEditor(week: Binding(get: { p.week }, set: { p.schedule = Schedule.sorted($0) }),
                               wake: Binding(get: { p.wake }, set: { p.wakeHour = $0 }),
                               bed: Binding(get: { p.bed }, set: { p.bedHour = $0 }),
                               liftWeek: liftWeek)
        }
    }

    private var goal: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Your goal").font(.largeTitle.weight(.bold))
            ForEach(Goal.allCases) { g in
                ChoiceRow(title: g.name, detail: g.detail, selected: p.goal == g) {
                    p.goal = g
                    p.weeklyRate = g == .gain ? 0.0025 : 0.005
                }
            }
            if p.goal != .maintain {
                Text(p.goal == .cut ? "FEAST starts at 0.5 % of your weight a week, the rate that keeps the most muscle. You can change it in You."
                     : "FEAST starts at 0.25 % a week, so most of the gain is muscle.")
                    .font(.subheadline).foregroundStyle(.secondary)
            }
        }
    }

    private var done: some View {
        let rest = Targets.day(p, sessions: [])
        // The biggest training day of the week, to show what a fight day looks like.
        let days = (1...7).map { d -> (Int, DayTargets) in
            let date = nextDate(weekday: d)
            return (d, Targets.day(p, sessions: Schedule.sessions(on: date, week: p.week)))
        }
        let big = days.max { $0.1.kcal < $1.1.kcal }
        return VStack(alignment: .leading, spacing: 14) {
            Text("Your targets").font(.largeTitle.weight(.bold))
            row("Rest day", rest)
            if let big, big.1.kcal > rest.kcal {
                row("\(Schedule.weekdayName(big.0)) · \(big.1.load.name.lowercased())", big.1)
            }
            Text("Every day is set from that day's training, and Today lays out your meals around each session: before, during and after. Tap the big number on Today to see how it was worked out.")
                .font(.subheadline).foregroundStyle(.secondary)
        }
    }

    private func row(_ title: String, _ t: DayTargets) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title.uppercased()).font(.caption.weight(.heavy)).foregroundStyle(Theme.accent)
            HStack {
                BigNumber(value: "\(Int(t.kcal))", label: "kcal")
                BigNumber(value: "\(Int(t.protein))", label: "protein g").foregroundStyle(Theme.protein)
                BigNumber(value: "\(Int(t.carbs))", label: "carbs g").foregroundStyle(Theme.carbs)
                BigNumber(value: "\(Int(t.fat))", label: "fat g").foregroundStyle(Theme.fat)
            }
        }
        .card()
    }

    private func nextDate(weekday d: Int) -> Date {
        let today = Calendar.current.startOfDay(for: Date())
        let offset = (d - Schedule.weekday(today) + 7) % 7
        return Calendar.current.date(byAdding: .day, value: offset, to: today) ?? today
    }
}
