import SwiftUI

/// Today: what's left, what's next, and the day hour by hour.
struct TodayView: View {
    @EnvironmentObject private var store: Store
    @EnvironmentObject private var nav: AppNav
    @State private var editing: Entry?
    @State private var showWhy = false
    @State private var weighIn: Double?
    @State private var showWeek = false
    @State private var naming: [Entry]?
    @State private var mealName = ""
    /// Photographed meals opened to show their parts.
    @State private var openMeals: Set<UUID> = []

    var body: some View {
        NavigationStack {
            TimelineView(.periodic(from: .now, by: 60)) { context in
                let now = context.date
                let entries = FoodLog.day(store.entries, now)
                let eaten = FoodLog.totals(entries)
                let sessions = store.training(on: now)
                let plan = store.mealPlan(on: now, now: now)
                ScrollView {
                    VStack(spacing: 16) {
                        if let t = store.targets(on: now) {
                            summary(t, eaten)
                            if let due = store.dueCheckIn(now: now) { checkIn(due) }
                            if !t.warnings.isEmpty { warnings(t.warnings) }
                            training(sessions, t)
                            coach(MealPlan.next(plan, now: now), now: now)
                        }
                        timeline(entries, sessions, plan, now)
                        waterCard(now)
                        if !store.weighIns.contains(where: { Calendar.current.isDateInToday($0.date) }) { weighInCard }
                    }
                    .padding(16)
                }
            }
            .background(Theme.canvas.ignoresSafeArea())
            .navigationTitle("Today")
            .familyToolbar()
            .sheet(item: $editing) { e in EntryEditView(entry: e).presentationDetents([.medium, .large]) }
            .sheet(isPresented: $showWhy) { WhyView().presentationDetents([.medium, .large]) }
            .alert("Save this meal", isPresented: Binding(get: { naming != nil }, set: { if !$0 { naming = nil } })) {
                TextField("Name, like \"Meal-prep box\"", text: $mealName)
                Button("Save") {
                    if let items = naming { store.saveMeal(name: mealName, items: items); Feedback.play(.saved) }
                    naming = nil; mealName = ""
                }
                Button("Cancel", role: .cancel) { naming = nil; mealName = "" }
            } message: {
                Text("Log it again in one tap from +.")
            }
            .sheet(isPresented: $showWeek) {
                NavigationStack {
                    TrainingWeekScreen()
                        .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { showWeek = false } } }
                }
            }
        }
    }

    // MARK: Summary

    private func summary(_ t: DayTargets, _ eaten: Nutrients) -> some View {
        let left = t.kcal - eaten.kcal
        return VStack(spacing: 14) {
            Button { showWhy = true } label: {
                VStack(spacing: 2) {
                    Text(left >= 0 ? "\(Int(left))" : "+\(Int(-left))")
                        .font(Theme.number(64))
                        .foregroundStyle(left >= 0 ? Color.primary : Color.orange)
                        .contentTransition(.numericText())
                    Text(left >= 0 ? "kcal left of \(Int(t.kcal))" : "kcal over \(Int(t.kcal))")
                        .font(.subheadline).foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity)
            }
            .buttonStyle(.plain)
            .accessibilityHint("Shows how today's targets were set")
            VStack(spacing: 10) {
                MacroBar(name: "PROTEIN", eaten: eaten.protein, target: t.protein, color: Theme.protein)
                MacroBar(name: "CARBS", eaten: eaten.carbs, target: t.carbs, color: Theme.carbs)
                MacroBar(name: "FAT", eaten: eaten.fat, target: t.fat, color: Theme.fat)
            }
        }
        .card()
    }

    private func warnings(_ list: [String]) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            ForEach(list, id: \.self) { w in
                Label(w, systemImage: "exclamationmark.triangle.fill").font(.subheadline)
            }
        }
        .foregroundStyle(.orange)
        .card(tint: .orange)
    }

    // MARK: Training

    private func training(_ sessions: [TrainingSession], _ t: DayTargets) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text(t.load.name.uppercased()).font(.caption.weight(.heavy)).foregroundStyle(Theme.accent)
                Spacer()
                if t.trainingKcal > 0 {
                    Text("+\(Int(t.trainingKcal)) kcal").font(.caption.weight(.semibold).monospacedDigit()).foregroundStyle(.secondary)
                }
            }
            if sessions.isEmpty {
                Text(store.profile?.week.isEmpty ?? true ? "Add your kickboxing, sparring and gym times, and FEAST plans your meals around them."
                     : "Nothing planned today. Meals are spread evenly.")
                    .font(.subheadline).foregroundStyle(.secondary)
            }
            if store.profile?.week.isEmpty ?? true {
                Button { showWeek = true } label: { Label("Set up my training week", systemImage: "calendar.badge.plus") }
                    .buttonStyle(SecondaryButtonStyle())
            }
            if !sessions.isEmpty {
                ForEach(sessions) { s in
                    HStack(spacing: 12) {
                        Image(systemName: s.kind.symbol).font(.title3).foregroundStyle(Theme.accent).frame(width: 30)
                        VStack(alignment: .leading, spacing: 1) {
                            Text(s.kind.name).font(.headline)
                            Text("\(s.start.clock) · \(Int(s.minutes)) min · \(s.from)")
                                .font(.caption).foregroundStyle(.secondary)
                        }
                        Spacer()
                        Image(systemName: s.done ? "checkmark.circle.fill" : "clock")
                            .foregroundStyle(s.done ? Color.green : Color.secondary)
                    }
                }
            }
        }
        .card()
    }

    // MARK: Coach

    private func coach(_ m: PlannedMeal?, now: Date) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("NEXT MEAL · COACH").font(.caption.weight(.heavy)).foregroundStyle(Theme.accent)
                Spacer()
                if let m { Text(when(m.time, now)).font(.caption.weight(.semibold).monospacedDigit()).foregroundStyle(.secondary) }
            }
            if let m {
                Label(m.kind.name, systemImage: m.kind.symbol).font(.title3.weight(.bold))
                Text(m.detail).font(.subheadline).foregroundStyle(.secondary)
                HStack(spacing: 14) {
                    if m.protein >= 1 { target("\(Int(m.protein.rounded())) g", "protein", Theme.protein) }
                    if m.carbs >= 1 { target("\(Int(m.carbs.rounded())) g", "carbs", Theme.carbs) }
                    if m.lowFatFibre { target("low", "fat & fibre", .secondary) }
                    else if m.fat >= 1 { target("\(Int(m.fat.rounded())) g", "fat", Theme.fat) }
                }
                Button { nav.logAt = .now } label: {
                    Label("Log it", systemImage: "plus")
                }
                .buttonStyle(PrimaryButtonStyle())
            } else {
                Text("That's today's meals. Water if you're thirsty.").font(.title3.weight(.bold))
            }
        }
        .card()
    }

    private func when(_ t: Date, _ now: Date) -> String {
        let min = Int(t.timeIntervalSince(now) / 60)
        if min <= 5 { return "now" }
        if min < 60 { return "\(t.clock) · in \(min) min" }
        return "\(t.clock) · in \(min / 60) h \(min % 60 > 0 ? "\(min % 60) min" : "")"
    }

    private func target(_ v: String, _ l: String, _ c: Color) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(v).font(Theme.number(22)).foregroundStyle(c)
            Text(l).font(.caption).foregroundStyle(.secondary)
        }
    }

    // MARK: Timeline

    private func timeline(_ entries: [Entry], _ sessions: [TrainingSession], _ plan: [PlannedMeal], _ now: Date) -> some View {
        let byHour = FoodLog.byHour(entries)
        let cal = Calendar.current
        let nowHour = cal.component(.hour, from: now)
        return VStack(alignment: .leading, spacing: 0) {
            SectionTitle("Hour by hour").padding(.bottom, 8)
            ForEach(Array(hours(entries, plan, now)), id: \.self) { h in
                let items = byHour[h] ?? []
                let training = sessions.filter { cal.component(.hour, from: $0.start) == h }
                let planned = plan.filter { !$0.done && $0.kind != .during && cal.component(.hour, from: $0.time) == h }
                HStack(alignment: .top, spacing: 10) {
                    Text(String(format: "%02d", h))
                        .font(.caption.weight(h == nowHour ? .heavy : .regular).monospacedDigit())
                        .foregroundStyle(h == nowHour ? Theme.accent : Color.secondary)
                        .frame(width: 24, alignment: .leading)
                        .padding(.top, 9)
                    VStack(alignment: .leading, spacing: 6) {
                        ForEach(training) { s in
                            Label("\(s.kind.name) · \(Int(s.minutes)) min", systemImage: s.kind.symbol)
                                .font(.caption.weight(.bold))
                                .foregroundStyle(.white)
                                .padding(.horizontal, 10).padding(.vertical, 6)
                                .background(Theme.accent.opacity(s.done ? 0.9 : 0.45), in: RoundedRectangle(cornerRadius: 8))
                        }
                        ForEach(FoodLog.groups(items)) { g in
                            if g.name != nil { mealRow(g) } else { ForEach(g.entries) { e in entryRow(e) } }
                        }
                        ForEach(planned) { m in plannedRow(m, now) }
                        if items.isEmpty && training.isEmpty && planned.isEmpty {
                            Button { nav.logAt = LogTime(date: at(hour: h, on: now)) } label: {
                                HStack { Spacer() }.frame(height: 30).contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel("Log food at \(h):00")
                        } else {
                            Button { nav.logAt = LogTime(date: at(hour: h, on: now)) } label: {
                                Label("Add", systemImage: "plus").font(.caption.weight(.semibold))
                            }
                            .buttonStyle(.plain)
                            .foregroundStyle(Theme.accent)
                            .padding(.bottom, 4)
                        }
                    }
                }
                .overlay(alignment: .top) {
                    if h == nowHour {
                        Rectangle().fill(Theme.accent).frame(height: 1.5)
                            .offset(y: CGFloat(cal.component(.minute, from: now)) / 60 * 30)
                            .padding(.leading, 34)
                            .allowsHitTesting(false)
                    }
                }
                Divider().padding(.leading, 34)
            }
            incompleteToggle(now).padding(.top, 10)
        }
        .card()
    }

    /// Lets FEAST skip a day you didn't fully log when it learns your burn.
    private func incompleteToggle(_ now: Date) -> some View {
        let off = store.isIncomplete(now)
        return Button {
            store.setIncomplete(now, !off)
            Feedback.play(.selection)
        } label: {
            Label(off ? "Today won't count when FEAST learns your burn · Undo" : "Missed logging something? Don't learn from today",
                  systemImage: off ? "eye.slash" : "eye")
                .font(.caption.weight(.semibold))
                .foregroundStyle(off ? Color.orange : Color.secondary)
        }
        .buttonStyle(.plain)
    }

    // MARK: Check-in

    private func checkIn(_ due: (estimate: Adaptive.Estimate, proposal: Double, current: Double)) -> some View {
        let e = due.estimate
        let direction = due.proposal > due.current ? "up" : due.proposal < due.current ? "down" : nil
        return VStack(alignment: .leading, spacing: 10) {
            Text("WEEKLY CHECK-IN").font(.caption.weight(.heavy)).foregroundStyle(Theme.accent)
            Text("You burn about \(Int(e.observedBaseline)) kcal a day outside training").font(.title3.weight(.bold))
            Text("From \(e.loggedDays) days of food (\(Int(e.intake)) kcal on average) and your weight \(e.weeklyChange < 0 ? "going down" : "going up") \(String(format: "%.2f", abs(e.weeklyChange))) kg a week\(e.cycleAligned ? ", over one full cycle" : "").")
                .font(.subheadline).foregroundStyle(.secondary)
            if let direction {
                Text("FEAST uses \(Int(due.current)) now. Moving halfway, to \(Int(due.proposal)), puts every day's target \(direction) by \(Int(abs(due.proposal - due.current))) kcal.")
                    .font(.subheadline)
                HStack(spacing: 10) {
                    Button("Not now") { store.answerCheckIn(accept: false); Feedback.play(.selection) }
                        .buttonStyle(SecondaryButtonStyle())
                    Button("Update targets") { store.answerCheckIn(accept: true); Feedback.play(.saved) }
                        .buttonStyle(PrimaryButtonStyle())
                }
            } else {
                Text("That matches what FEAST uses. Nothing to change.").font(.subheadline)
                Button("OK") { store.answerCheckIn(accept: true); Feedback.play(.selection) }
                    .buttonStyle(SecondaryButtonStyle())
            }
        }
        .card(tint: Theme.accent)
    }

    /// The timeline's hours: the usual 6–23, widened by what's logged and planned.
    private func hours(_ entries: [Entry], _ plan: [PlannedMeal], _ now: Date) -> ClosedRange<Int> {
        let base = FoodLog.hours(for: entries, now: now)
        let ph = plan.map { Calendar.current.component(.hour, from: $0.time) }
        return min(base.lowerBound, ph.min() ?? 23)...max(base.upperBound, ph.max() ?? 0)
    }

    /// A meal still to come: dashed, with its macros. Tap to log at its time.
    private func plannedRow(_ m: PlannedMeal, _ now: Date) -> some View {
        Button { nav.logAt = LogTime(date: m.time < now ? now : m.time) } label: {
            HStack(spacing: 10) {
                Image(systemName: m.kind.symbol).foregroundStyle(Theme.accent).frame(width: 20)
                VStack(alignment: .leading, spacing: 2) {
                    Text("\(m.time.clock) · \(m.kind.name)").font(.subheadline.weight(.semibold))
                    HStack(spacing: 6) {
                        MacroLine(n: Nutrients(kcal: m.kcal, protein: m.protein, carbs: m.carbs, fat: m.fat))
                        if m.lowFatFibre { Text("low fat").font(.caption).foregroundStyle(.secondary) }
                    }
                }
                Spacer()
                Text("\(Int(m.kcal.rounded()))").font(.subheadline.weight(.bold).monospacedDigit()).foregroundStyle(.secondary)
            }
            .padding(10)
            .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(Theme.accent.opacity(0.6), style: StrokeStyle(lineWidth: 1.2, dash: [5, 4])))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Planned \(m.kind.name) at \(m.time.clock): \(Int(m.protein)) grams protein, \(Int(m.carbs)) grams carbs. Tap to log.")
    }

    /// A meal logged from a photo: one row, opening to its ingredients.
    private func mealRow(_ g: FoodLog.Group) -> some View {
        let n = FoodLog.totals(g.entries)
        let open = openMeals.contains(g.id)
        return VStack(alignment: .leading, spacing: 0) {
            Button {
                withAnimation(.snappy) { if open { openMeals.remove(g.id) } else { openMeals.insert(g.id) } }
            } label: {
                HStack(alignment: .top) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(g.name ?? "Meal").font(.subheadline.weight(.semibold)).lineLimit(1)
                        HStack(spacing: 6) {
                            Label("\(g.entries.count)", systemImage: open ? "chevron.up" : "chevron.down")
                                .font(.caption).foregroundStyle(.secondary)
                            MacroLine(n: n)
                        }
                    }
                    Spacer()
                    Text("\(Int(n.kcal.rounded()))").font(.subheadline.weight(.bold).monospacedDigit())
                }
                .padding(.vertical, 6)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("\(g.name ?? "Meal"), \(g.entries.count) foods, \(Int(n.kcal.rounded())) calories. \(open ? "Hide" : "Show") foods")
            .contextMenu {
                Button { store.log(FoodLog.copy(g.entries, to: Date())); Feedback.play(.added) } label: { Label("Have it again now", systemImage: "arrow.clockwise") }
                Button { mealName = g.name ?? ""; naming = g.entries } label: { Label("Save this meal", systemImage: "star") }
                Button(role: .destructive) { g.entries.forEach { store.delete($0) }; Feedback.play(.deleted) } label: { Label("Delete", systemImage: "trash") }
            }
            if open {
                ForEach(g.entries) { e in entryRow(e) }.padding(.leading, 12)
            }
        }
    }

    private func entryRow(_ e: Entry) -> some View {
        Button { editing = e } label: {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(e.name).font(.subheadline.weight(.semibold)).lineLimit(1)
                    HStack(spacing: 6) {
                        if e.grams > 0 { Text("\(Int(e.grams.rounded())) g").font(.caption).foregroundStyle(.secondary) }
                        MacroLine(n: e.nutrients)
                    }
                }
                Spacer()
                Text("\(Int(e.nutrients.kcal.rounded()))").font(.subheadline.weight(.bold).monospacedDigit())
            }
            .padding(.vertical, 6)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .contextMenu {
            Button { relog(e) } label: { Label("Have it again now", systemImage: "arrow.clockwise") }
            Button {
                naming = FoodLog.meals(FoodLog.day(store.entries, e.date)).first { $0.contains { $0.id == e.id } } ?? [e]
            } label: { Label("Save this meal", systemImage: "star") }
            Button(role: .destructive) { store.delete(e); Feedback.play(.deleted) } label: { Label("Delete", systemImage: "trash") }
        }
    }

    private func relog(_ e: Entry) {
        var copy = e
        copy.id = UUID()
        copy.date = Date()
        copy.mealID = nil
        copy.mealName = nil
        store.log(copy)
        Feedback.play(.added)
    }

    private func at(hour h: Int, on day: Date) -> Date {
        let cal = Calendar.current
        if cal.component(.hour, from: day) == h { return day }
        return cal.date(bySettingHour: h, minute: 0, second: 0, of: day) ?? day
    }

    // MARK: Water and weight

    private func waterCard(_ now: Date) -> some View {
        let ml = store.water(on: now)
        let target = store.waterTarget(on: now)
        return HStack(spacing: 12) {
            Image(systemName: "drop.fill").font(.title2).foregroundStyle(Theme.water)
            VStack(alignment: .leading, spacing: 0) {
                Text(ml >= 1000 ? String(format: "%.1f L", ml / 1000) : "\(Int(ml)) ml").font(Theme.number(22))
                Text(target.map { String(format: "of %.1f L to drink today", $0 / 1000) } ?? "water today")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
            if ml > 0 {
                Button { store.undoWater(); Feedback.play(.deleted) } label: {
                    Image(systemName: "arrow.uturn.backward").frame(width: 40, height: 40)
                }
                .buttonStyle(.plain)
                .foregroundStyle(.secondary)
                .accessibilityLabel("Undo last water")
            }
            Button { store.addWater(250); Feedback.play(.water) } label: {
                Text("+250 ml").font(.subheadline.weight(.bold)).padding(.horizontal, 14).frame(height: 40)
                    .background(Theme.water.opacity(0.2), in: Capsule())
                    .foregroundStyle(Theme.water)
            }
            .buttonStyle(.plain)
        }
        .card()
    }

    private var weighInCard: some View {
        let p = store.profile
        let value = weighIn ?? p?.bodyWeight ?? 75
        return VStack(alignment: .leading, spacing: 10) {
            Text("MORNING WEIGH-IN").font(.caption.weight(.heavy)).foregroundStyle(Theme.accent)
            Text("After the toilet, before food. Shared with FIGHT and LIFT, and it keeps your targets right.")
                .font(.subheadline).foregroundStyle(.secondary)
            ValueStepper(label: "kg", value: Binding(get: { value }, set: { weighIn = $0 }), step: 0.1, range: 30...250, decimals: true)
            Button("Save weight") {
                store.logWeight(value)
                weighIn = nil
                Feedback.play(.saved)
            }
            .buttonStyle(SecondaryButtonStyle())
        }
        .card()
    }
}

/// "How this was set": every number on Today and the rule behind it.
struct WhyView: View {
    @EnvironmentObject private var store: Store
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                if let t = store.targets(on: Date()) {
                    Section("Today") {
                        LabeledContent("Calories", value: "\(Int(t.kcal)) kcal")
                        LabeledContent("Protein", value: "\(Int(t.protein)) g")
                        LabeledContent("Carbs", value: "\(Int(t.carbs)) g")
                        LabeledContent("Fat", value: "\(Int(t.fat)) g")
                        LabeledContent("You burn about", value: "\(Int(t.burn)) kcal")
                    }
                    Section("How it was worked out") {
                        ForEach(t.reasons, id: \.self) { Text($0).font(.subheadline) }
                        if let p = store.profile, !Energy.bodyFat(p).measured {
                            Text("Body fat is estimated from your height and weight (Deurenberg 1991). Add a measured value in You for a closer number.")
                                .font(.subheadline).foregroundStyle(.secondary)
                        }
                    }
                    if let p = store.profile, !p.week.isEmpty {
                        let w = Schedule.summary(p.week)
                        Section("Your training week") {
                            LabeledContent("Fight sessions", value: "\(w.fightSessions) · \(String(format: "%.1f", w.fightHours)) h")
                            LabeledContent("Gym and runs", value: "\(w.sessions - w.fightSessions)")
                            LabeledContent("Hard sessions", value: "\(w.hardSessions)")
                            Text("Each day is set from that day's sessions: what they burn (Compendium METs) and how much carbs they need (3–5 g/kg on light days up to 8–12 on very big ones). FIGHT and LIFT replace a matching session with what you actually did.")
                                .font(.subheadline).foregroundStyle(.secondary)
                        }
                    }
                    Section("Meal times") {
                        Text("Before training: a meal 2–3 h out with about 1 g of carbs per kg for each hour before, low in fat and fibre. During sessions over an hour: about 30 g of carbs an hour. After: 0.3 g/kg protein and 1–1.2 g/kg carbs within an hour. Protein spread over meals 3–5 h apart, and some before bed.")
                            .font(.subheadline)
                    }
                    let eaten = FoodLog.totals(FoodLog.day(store.entries, Date()))
                    Section {
                        LabeledContent("Water to drink", value: String(format: "%.1f L", (store.waterTarget(on: Date()) ?? 0) / 1000))
                        LabeledContent("Fibre", value: "\(Int((eaten.fiber ?? 0).rounded())) of \(Int(Targets.fibre(kcal: t.kcal))) g")
                        LabeledContent("Sodium so far", value: "\(Int((eaten.sodium ?? 0).rounded())) mg")
                    } header: { Text("Also today") } footer: {
                        Text("Water: EFSA 2010 (about 80 % of daily water from drinks) plus 0.5 L per hour of training. Fibre: 14 g per 1,000 kcal; keep it low in the meal before training. Sodium: no limit around training, as sweat losses vary a lot between fighters.")
                    }
                    Section("Sources") {
                        Text("Mifflin–St Jeor 1990 · Cunningham 1980 · FAO/WHO/UNU 2004 · Compendium of Physical Activities · Morton 2018 · Helms 2014 · ACSM/AND/DC 2016 · Jeukendrup 2014 · Moore 2015 · Burke 2017 · Areta 2013 · Res 2012 · Hall 2007 · Forbes 2000 · Walker 2005 · EFSA 2010 · IOM 2005 · ACSM 2007 · IOC REDs 2023")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                }
            }
            .navigationTitle("Today's targets")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        }
    }
}
