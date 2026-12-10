import SwiftUI

/// Your training week: every kickboxing class, sparring, gym session and run, with its time.
/// FEAST sets each day's food and meal times from it. Used in onboarding and in You.
struct TrainingWeekEditor: View {
    @Binding var week: [WeeklySession]
    @Binding var wake: Int
    @Binding var bed: Int
    /// LIFT's shared week, offered as a starting point when there is one.
    var liftWeek: [WeeklySession] = []

    @State private var draft: WeekDraft?

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            summary
            if week.isEmpty && !liftWeek.isEmpty {
                Button {
                    week = liftWeek
                    Feedback.play(.saved)
                } label: {
                    Label("Copy my week from LIFT (\(liftWeek.count) sessions)", systemImage: "arrow.down.circle.fill")
                }
                .buttonStyle(SecondaryButtonStyle())
            }
            VStack(spacing: 0) {
                ForEach(1...7, id: \.self) { d in
                    dayRow(d)
                    if d < 7 { Divider() }
                }
            }
            .card()
            VStack(spacing: 4) {
                Stepper(value: $wake, in: 4...11) {
                    Label("Up at \(String(format: "%02d:00", wake))", systemImage: "sunrise.fill")
                }
                Stepper(value: $bed, in: 20...23) {
                    Label("Bed at \(String(format: "%02d:00", bed))", systemImage: "moon.fill")
                }
            }
            .font(.subheadline.weight(.semibold))
            .card()
        }
        .sheet(item: $draft) { d in
            SessionEditor(draft: d) { saved in
                apply(saved)
            } onDelete: {
                week.removeAll { $0.id == d.session.id }
                draft = nil
                Feedback.play(.deleted)
            }
            .presentationDetents([.large])
        }
    }

    private var summary: some View {
        let s = Schedule.summary(week)
        return HStack {
            BigNumber(value: "\(s.fightSessions)", label: "fight sessions")
            BigNumber(value: hours(s.fightHours), label: "hours fighting")
            BigNumber(value: "\(s.sessions - s.fightSessions)", label: "gym & runs")
            BigNumber(value: "\(s.hardSessions)", label: "hard")
        }
        .card()
    }

    private func hours(_ h: Double) -> String { h == h.rounded() ? "\(Int(h))" : String(format: "%.1f", h) }

    private func dayRow(_ d: Int) -> some View {
        let sessions = Schedule.sorted(week.filter { $0.weekday == d })
        return HStack(alignment: .top, spacing: 10) {
            Text(Schedule.weekdayShort(d)).font(.subheadline.weight(.heavy))
                .frame(width: 38, alignment: .leading)
                .padding(.top, 8)
            VStack(alignment: .leading, spacing: 6) {
                if sessions.isEmpty {
                    Text("Rest").font(.subheadline).foregroundStyle(.secondary).padding(.top, 8)
                }
                ForEach(sessions) { s in
                    Button { draft = WeekDraft(session: s, days: [d], isNew: false) } label: {
                        HStack(spacing: 8) {
                            Image(systemName: s.kind.symbol).foregroundStyle(Theme.accent).frame(width: 22)
                            Text("\(s.timeText) · \(s.kind.name)").font(.subheadline.weight(.semibold))
                            Text("\(Int(s.minutes)) min · \(s.intensity.name.lowercased())")
                                .font(.caption).foregroundStyle(.secondary)
                            Spacer(minLength: 0)
                        }
                        .padding(.vertical, 6)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }
            Spacer(minLength: 0)
            Button {
                let last = week.last
                draft = WeekDraft(session: WeeklySession(weekday: d, hour: last?.hour ?? 19, minute: last?.minute ?? 0,
                                                     minutes: last?.minutes ?? 90, kind: last?.kind ?? .kickboxing,
                                                     intensity: last?.intensity ?? .moderate),
                              days: [d], isNew: true)
            } label: {
                Image(systemName: "plus").font(.subheadline.weight(.bold)).frame(width: 36, height: 36)
                    .background(Theme.raised, in: Circle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Add a session on \(Schedule.weekdayName(d))")
        }
        .padding(.vertical, 6)
    }

    private func apply(_ d: WeekDraft) {
        week.removeAll { $0.id == d.session.id }
        for (i, day) in d.days.sorted().enumerated() {
            var s = d.session
            s.weekday = day
            if i > 0 { s.id = UUID() }
            week.append(s)
        }
        week = Schedule.sorted(week)
        draft = nil
        Feedback.play(.saved)
    }
}

/// A session being added or changed. New sessions can go on several days at once.
struct WeekDraft: Identifiable {
    var id = UUID()
    var session: WeeklySession
    var days: Set<Int>
    var isNew: Bool
}

private struct SessionEditor: View {
    @State var draft: WeekDraft
    let onSave: (WeekDraft) -> Void
    let onDelete: () -> Void
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    SectionTitle("What")
                    LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 10) {
                        ForEach(TrainingSession.Kind.allCases, id: \.self) { k in
                            ChoiceRow(title: k.name, selected: draft.session.kind == k) {
                                draft.session.kind = k
                                if k == .sparring { draft.session.intensity = .hard }
                                Feedback.play(.selection)
                            }
                        }
                    }
                    SectionTitle(draft.isNew ? "Days" : "Day")
                    HStack(spacing: 6) {
                        ForEach(1...7, id: \.self) { d in
                            let on = draft.days.contains(d)
                            Button {
                                if draft.isNew {
                                    if on && draft.days.count > 1 { draft.days.remove(d) } else { draft.days.insert(d) }
                                } else {
                                    draft.days = [d]
                                }
                                Feedback.play(.selection)
                            } label: {
                                Text(String(Schedule.weekdayShort(d).prefix(2)))
                                    .font(.subheadline.weight(.bold))
                                    .frame(maxWidth: .infinity, minHeight: 44)
                                    .background(on ? Theme.accent : Theme.card, in: RoundedRectangle(cornerRadius: 10))
                                    .foregroundStyle(on ? Color.white : Color.primary)
                            }
                            .buttonStyle(.plain)
                            .accessibilityAddTraits(on ? .isSelected : [])
                            .accessibilityLabel(Schedule.weekdayName(d))
                        }
                    }
                    SectionTitle("Starts at")
                    DatePicker("Starts at", selection: time, displayedComponents: .hourAndMinute)
                        .datePickerStyle(.wheel)
                        .labelsHidden()
                        .frame(maxWidth: .infinity)
                        .frame(height: 140)
                        .clipped()
                    ValueStepper(label: "minutes", value: $draft.session.minutes, step: 15, range: 15...300)
                    SectionTitle("How hard")
                    ForEach(TrainingSession.Intensity.allCases, id: \.self) { i in
                        ChoiceRow(title: i.name, detail: i.detail, selected: draft.session.intensity == i) {
                            draft.session.intensity = i
                            Feedback.play(.selection)
                        }
                    }
                    if !draft.isNew {
                        Button("Remove this session", role: .destructive) { onDelete() }
                            .frame(maxWidth: .infinity, minHeight: 44)
                    }
                }
                .padding(16)
            }
            .background(Theme.canvas.ignoresSafeArea())
            .navigationTitle(draft.isNew ? "Add training" : "Training")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") { onSave(draft) }.fontWeight(.bold)
                }
            }
        }
    }

    /// The start time as a Date for the wheel, kept as hour and minute.
    private var time: Binding<Date> {
        Binding(get: {
            Calendar.current.date(bySettingHour: draft.session.hour, minute: draft.session.minute, second: 0, of: Date()) ?? Date()
        }, set: { d in
            draft.session.hour = Calendar.current.component(.hour, from: d)
            draft.session.minute = Calendar.current.component(.minute, from: d)
        })
    }
}

/// The training week as its own screen, from You.
struct TrainingWeekScreen: View {
    @EnvironmentObject private var store: Store

    var body: some View {
        ScrollView {
            if let p = store.profile {
                VStack(alignment: .leading, spacing: 14) {
                    Text("FEAST plans each day's calories, carbs and meal times around these. FIGHT and LIFT sessions take the place of a matching one here.")
                        .font(.subheadline).foregroundStyle(.secondary)
                    TrainingWeekEditor(week: bind(p, get: \.week, set: { $0.schedule = Schedule.sorted($1) }),
                                       wake: bind(p, get: \.wake, set: { $0.wakeHour = $1 }),
                                       bed: bind(p, get: \.bed, set: { $0.bedHour = $1 }),
                                       liftWeek: store.liftWeek)
                }
                .padding(16)
            }
        }
        .background(Theme.canvas.ignoresSafeArea())
        .navigationTitle("Training week")
        .navigationBarTitleDisplayMode(.inline)
    }

    private func bind<T>(_ p: Profile, get: @escaping (Profile) -> T, set: @escaping (inout Profile, T) -> Void) -> Binding<T> {
        Binding(get: { get(store.profile ?? p) }, set: { v in
            guard var q = store.profile else { return }
            set(&q, v)
            store.saveProfile(q)
        })
    }
}
