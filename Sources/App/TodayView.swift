import SwiftUI

/// Today: what's left, what's next, and the day hour by hour.
struct TodayView: View {
    @EnvironmentObject private var store: Store
    @EnvironmentObject private var nav: AppNav
    @State private var editing: Entry?
    @State private var showWhy = false
    @State private var weighIn: Double?

    var body: some View {
        NavigationStack {
            TimelineView(.periodic(from: .now, by: 60)) { context in
                let now = context.date
                let entries = FoodLog.day(store.entries, now)
                let eaten = FoodLog.totals(entries)
                let sessions = store.training(on: now)
                ScrollView {
                    VStack(spacing: 16) {
                        if let t = store.targets(on: now), let p = store.profile {
                            summary(t, eaten)
                            if !t.warnings.isEmpty { warnings(t.warnings) }
                            training(sessions, t)
                            coach(Timing.next(now: now, sessions: sessions, targets: t, eaten: eaten, bodyWeight: p.bodyWeight,
                                              lastProteinMeal: entries.last(where: { $0.nutrients.protein >= 15 })?.date))
                        }
                        timeline(entries, sessions, now)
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
                Text(FamilyLinkIO.isAvailable ? "No training from FIGHT or LIFT today." : "Open FIGHT or LIFT once to link your training.")
                    .font(.subheadline).foregroundStyle(.secondary)
            } else {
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

    private func coach(_ a: MealAdvice) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("NEXT · COACH").font(.caption.weight(.heavy)).foregroundStyle(Theme.accent)
            Text(a.title).font(.title3.weight(.bold))
            Text(a.detail).font(.subheadline).foregroundStyle(.secondary)
            if a.protein > 0 || a.carbs > 0 {
                HStack(spacing: 14) {
                    if a.protein > 0 { target("\(Int(a.protein)) g", "protein", Theme.protein) }
                    if a.carbs > 0 { target("\(Int(a.carbs)) g", "carbs", Theme.carbs) }
                    if a.lowFatFibre { target("low", "fat & fibre", .secondary) }
                }
                Button { nav.logAt = .now } label: { Label("Log a meal", systemImage: "plus") }
                    .buttonStyle(PrimaryButtonStyle())
            }
        }
        .card()
    }

    private func target(_ v: String, _ l: String, _ c: Color) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(v).font(Theme.number(22)).foregroundStyle(c)
            Text(l).font(.caption).foregroundStyle(.secondary)
        }
    }

    // MARK: Timeline

    private func timeline(_ entries: [Entry], _ sessions: [TrainingSession], _ now: Date) -> some View {
        let byHour = FoodLog.byHour(entries)
        let cal = Calendar.current
        let nowHour = cal.component(.hour, from: now)
        return VStack(alignment: .leading, spacing: 0) {
            SectionTitle("Hour by hour").padding(.bottom, 8)
            ForEach(Array(FoodLog.hours(for: entries, now: now)), id: \.self) { h in
                let items = byHour[h] ?? []
                let training = sessions.filter { cal.component(.hour, from: $0.start) == h }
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
                        ForEach(items) { e in entryRow(e) }
                        if items.isEmpty && training.isEmpty {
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
        }
        .card()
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
            Button(role: .destructive) { store.delete(e); Feedback.play(.deleted) } label: { Label("Delete", systemImage: "trash") }
        }
    }

    private func relog(_ e: Entry) {
        var copy = e
        copy.id = UUID()
        copy.date = Date()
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
        return HStack(spacing: 12) {
            Image(systemName: "drop.fill").font(.title2).foregroundStyle(Theme.water)
            VStack(alignment: .leading, spacing: 0) {
                Text(ml >= 1000 ? String(format: "%.1f L", ml / 1000) : "\(Int(ml)) ml").font(Theme.number(22))
                Text("water today").font(.caption).foregroundStyle(.secondary)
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
                    Section("Sources") {
                        Text("Mifflin–St Jeor 1990 · Cunningham 1980 · FAO/WHO/UNU 2004 · Compendium of Physical Activities · Morton 2018 · Helms 2014 · ACSM/AND/DC 2016 · Hall 2007 · IOC REDs 2023")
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
