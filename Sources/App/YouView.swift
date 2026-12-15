import SwiftUI

/// You: body, goal, and settings. Same place as in FIGHT and LIFT (your initials, top right).
struct YouView: View {
    @EnvironmentObject private var store: Store
    @EnvironmentObject private var health: Health
    @Environment(\.dismiss) private var dismiss
    @AppStorage(Feedback.soundsKey) private var sounds = true
    @State private var confirmReset = false

    var body: some View {
        NavigationStack {
            Form {
                if let p = store.profile {
                    Section("You") {
                        TextField("Name", text: bind(p, \.name))
                        Picker("Sex", selection: bind(p, \.sex)) { ForEach(Sex.allCases) { Text($0.name).tag($0) } }
                        Stepper("Age \(p.age)", value: bind(p, \.age), in: 14...90)
                        Stepper("Height \(Int(p.heightCm)) cm", value: bind(p, \.heightCm), in: 120...230, step: 1)
                        LabeledContent("Weight", value: String(format: "%.1f kg", p.bodyWeight))
                        Toggle("I know my body fat", isOn: Binding(get: { p.bodyFatPercent != nil }, set: { on in
                            var q = p; q.bodyFatPercent = on ? Energy.bodyFat(p).percent.rounded() : nil; store.saveProfile(q)
                        }))
                        if let bf = p.bodyFatPercent {
                            Stepper("Body fat \(Int(bf)) %", value: Binding(get: { bf }, set: { v in
                                var q = p; q.bodyFatPercent = v; store.saveProfile(q)
                            }), in: 4...50, step: 1)
                        }
                    }
                    Section {
                        NavigationLink {
                            TrainingWeekScreen()
                        } label: {
                            let w = Schedule.summary(p.week)
                            LabeledContent("Training week", value: p.week.isEmpty ? "Not set" : "\(w.sessions) sessions · \(String(format: "%.1f", w.hours)) h")
                        }
                    } header: { Text("Training") } footer: {
                        Text("Your kickboxing, sparring, gym and runs, with times. Each day's food and meal times are planned around them.")
                    }
                    Section {
                        Picker("Day to day", selection: bind(p, \.lifestyle)) {
                            ForEach(Lifestyle.allCases) { Text($0.name).tag($0) }
                        }
                        Picker("Goal", selection: bind(p, \.goal)) {
                            ForEach(Goal.allCases) { Text($0.name).tag($0) }
                        }
                        if p.goal != .maintain {
                            Picker("Rate", selection: bind(p, \.weeklyRate)) {
                                ForEach(rates(p.goal), id: \.self) { r in Text(String(format: "%.2g %% a week", r * 100)).tag(r) }
                            }
                        }
                    } header: { Text("Goal") } footer: {
                        Text(p.goal == .cut ? "0.5 % a week keeps the most muscle (Garthe 2011). 1 % is the fastest FEAST plans."
                             : p.goal == .gain ? "0.25–0.5 % a week keeps fat gain small (Iraki 2019)." : "")
                    }
                    Section {
                        LabeledContent("Burn outside training", value: "\(Int(Energy.baseline(p))) kcal")
                        if p.learnedBaseline != nil {
                            LabeledContent("Formula says", value: "\(Int(Energy.formulaBaseline(p))) kcal")
                            Button("Use the formula again") { store.resetLearnedBurn() }
                        }
                    } header: { Text("Your burn") } footer: {
                        Text(p.learnedBaseline != nil
                             ? "Learned from your log and weight at the weekly check-ins. Training is added on top each day."
                             : "From the formula until two weeks of logging let FEAST learn your real number. Then it checks in once a week on Today.")
                    }
                    if let d = p.fightDate {
                        Section {
                            LabeledContent("Fight", value: d.formatted(date: .abbreviated, time: .omitted))
                        } footer: {
                            Text("From FIGHT or LIFT. The fight-week plan comes in a later version, and only with a coach or dietitian involved.")
                        }
                    }
                }
                Section {
                    NavigationLink {
                        PhotoMealSettings()
                    } label: {
                        Label("Photo meals", systemImage: "camera")
                    }
                } footer: {
                    Text("Your Gemini key, and what is sent when you photograph a meal.")
                }
                Section {
                    Toggle("Sounds", isOn: $sounds)
                        .onChange(of: sounds) { _, on in if on { Feedback.play(.added) } }
                    if health.isAvailable {
                        Toggle("Apple Health", isOn: Binding(get: { health.isOn }, set: { on in
                            if on { Task { _ = await health.connect() } } else { health.disconnect() }
                        }))
                    }
                    LabeledContent("FIGHT and LIFT", value: FamilyLinkIO.isAvailable ? "Linked" : "Not linked")
                } header: { Text("Settings") } footer: {
                    Text("Apple Health gets what you eat and drink and your weigh-ins. FEAST reads your weight and, if you track it, the start of each cycle, so it learns your burn over a whole cycle. FIGHT and LIFT share your training, fight date and weigh-ins with FEAST on this phone.")
                }
                Section {
                    Button("Delete all FEAST data", role: .destructive) { confirmReset = true }
                } footer: {
                    Text("Food data: your own foods, USDA FoodData Central and Open Food Facts (openfoodfacts.org, open data). Searches and barcodes go to Open Food Facts. Photo meals, if you set them up, send the photo and your description to Google's Gemini. Nothing else about you leaves the phone.")
                }
            }
            .navigationTitle("You")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
            .confirmationDialog("Delete everything?", isPresented: $confirmReset, titleVisibility: .visible) {
                Button("Delete all data", role: .destructive) { store.resetAll(); dismiss() }
            } message: {
                Text("Your log, foods and weigh-ins are removed from this phone. Apple Health keeps its copy.")
            }
        }
    }

    private func rates(_ g: Goal) -> [Double] {
        g == .cut ? [0.005, 0.0075, 0.01] : [0.0025, 0.005]
    }

    private func bind<T>(_ p: Profile, _ key: WritableKeyPath<Profile, T>) -> Binding<T> {
        Binding(get: { p[keyPath: key] }, set: { v in
            var q = p
            q[keyPath: key] = v
            store.saveProfile(q)
        })
    }
}
