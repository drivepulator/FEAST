import SwiftUI

// MARK: - Amount

/// How much: servings as one-tap chips, grams with − and +, and what that comes to.
struct FoodAmountView: View {
    let food: Food
    let at: Date
    let done: () -> Void

    @EnvironmentObject private var store: Store
    @State private var grams: Double = 100
    @State private var time = Date()
    @State private var ready = false

    var body: some View {
        let n = food.per100.scaled(toGrams: grams)
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(food.name).font(.title2.weight(.bold))
                    if let he = food.nameHe { Text(he).font(.subheadline).foregroundStyle(.secondary) }
                    HStack(spacing: 6) {
                        if let b = food.brand { Text(b) }
                        Text("·")
                        Text(food.source.label)
                        if food.source == .openFoodFacts && !food.per100.isConsistent {
                            Label("Check the label", systemImage: "exclamationmark.triangle.fill").foregroundStyle(.orange)
                        }
                    }
                    .font(.caption).foregroundStyle(.secondary)
                }

                if !food.servings.isEmpty {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 8) {
                            ForEach(food.servings) { s in chip(s.name, s.grams) }
                            chip("100 \(food.unit)", 100)
                        }
                    }
                }

                ValueStepper(label: food.unit, value: $grams, step: grams < 50 ? 5 : 10, range: 1...3000)

                HStack {
                    BigNumber(value: "\(Int(n.kcal.rounded()))", label: "kcal")
                    BigNumber(value: n.protein.macro, label: "protein").foregroundStyle(Theme.protein)
                    BigNumber(value: n.carbs.macro, label: "carbs").foregroundStyle(Theme.carbs)
                    BigNumber(value: n.fat.macro, label: "fat").foregroundStyle(Theme.fat)
                }
                .card()

                DatePicker("Time", selection: $time, displayedComponents: [.hourAndMinute])
                    .card()

                Button {
                    var f = food
                    // Database results become your foods, so they work offline and come up first next time.
                    if f.source != .builtin { f = store.saveFood(f) }
                    store.log(Entry(date: merged(time), food: f, grams: grams))
                    Feedback.play(.added)
                    done()
                } label: { Label("Add \(Int(grams.rounded())) \(food.unit)", systemImage: "plus") }
                .buttonStyle(PrimaryButtonStyle())

                per100Table
            }
            .padding(16)
        }
        .background(Theme.canvas.ignoresSafeArea())
        .navigationBarTitleDisplayMode(.inline)
        .onAppear {
            guard !ready else { return }
            ready = true
            grams = FoodLog.usualGrams(for: food, entries: store.entries)
            time = at
        }
    }

    private func chip(_ name: String, _ g: Double) -> some View {
        let on = abs(grams - g) < 0.5
        return Button {
            withAnimation(.snappy) { grams = g }
            Feedback.play(.selection)
        } label: {
            Text(name).font(.subheadline.weight(.semibold)).lineLimit(1)
                .padding(.horizontal, 12).frame(height: 36)
                .background(on ? Theme.accent : Theme.raised, in: Capsule())
                .foregroundStyle(on ? Color.white : Color.primary)
        }
        .buttonStyle(.plain)
    }

    private var per100Table: some View {
        let p = food.per100
        return MoreSection("Per 100 \(food.unit)", subtitle: "\(Int(p.kcal.rounded())) kcal", key: "per100") {
            VStack(spacing: 6) {
                row("Energy", "\(Int(p.kcal.rounded())) kcal")
                row("Protein", "\(p.protein.plain) g")
                row("Carbs", "\(p.carbs.plain) g")
                if let s = p.sugar { row("of which sugars", "\(s.plain) g") }
                row("Fat", "\(p.fat.plain) g")
                if let f = p.fiber { row("Fibre", "\(f.plain) g") }
                if let s = p.sodium { row("Sodium", "\(Int(s.rounded())) mg") }
                if let b = food.barcode { row("Barcode", b) }
            }
            .font(.subheadline)
        }
    }

    private func row(_ a: String, _ b: String) -> some View {
        HStack { Text(a).foregroundStyle(.secondary); Spacer(); Text(b).monospacedDigit() }
    }

    /// The picked time on the day being logged.
    private func merged(_ t: Date) -> Date {
        let cal = Calendar.current
        let c = cal.dateComponents([.hour, .minute], from: t)
        return cal.date(bySettingHour: c.hour ?? 12, minute: c.minute ?? 0, second: 0, of: at) ?? at
    }
}

// MARK: - Label

/// A food that isn't in any database: photograph the nutrition label (or type it), check, save.
struct LabelEntryView: View {
    let barcode: String?
    let onSaved: (Food) -> Void

    @EnvironmentObject private var store: Store
    @State private var showCamera = false
    @State private var reading = false
    @State private var name = ""
    @State private var brand = ""
    @State private var kcal: Double?
    @State private var protein: Double?
    @State private var carbs: Double?
    @State private var sugar: Double?
    @State private var fat: Double?
    @State private var fiber: Double?
    @State private var sodium: Double?
    @State private var serving: Double?
    @State private var drink = false
    @State private var note: String?

    private var per100: Nutrients {
        Nutrients(kcal: kcal ?? 0, protein: protein ?? 0, carbs: carbs ?? 0, fat: fat ?? 0, fiber: fiber, sugar: sugar, sodium: sodium)
    }
    private var canSave: Bool { !name.trimmingCharacters(in: .whitespaces).isEmpty && kcal != nil }

    var body: some View {
        Form {
            Section {
                Button { showCamera = true } label: {
                    HStack {
                        Label(kcal == nil ? "Photograph the label" : "Photograph again", systemImage: "camera.fill")
                        Spacer()
                        if reading { ProgressView() }
                    }
                }
            } footer: {
                Text(barcode == nil
                     ? "Hold the phone flat over the nutrition table, close enough to fill the frame. The numbers are read on your phone."
                     : "Barcode \(barcode!) isn't in Open Food Facts yet. Photograph its label once; next time it loads instantly.")
            }
            if let note {
                Section { Label(note, systemImage: "exclamationmark.triangle.fill").foregroundStyle(.orange).font(.subheadline) }
            }
            Section("Product") {
                TextField("Name", text: $name)
                TextField("Brand (optional)", text: $brand)
                Toggle("It's a drink (per 100 ml)", isOn: $drink)
            }
            Section {
                NumberField(label: "Energy", value: $kcal, unit: "kcal")
                NumberField(label: "Protein", value: $protein, tint: Theme.protein)
                NumberField(label: "Carbs", value: $carbs, tint: Theme.carbs)
                NumberField(label: "of which sugars", value: $sugar)
                NumberField(label: "Fat", value: $fat, tint: Theme.fat)
                NumberField(label: "Fibre", value: $fiber)
                NumberField(label: "Sodium", value: $sodium, unit: "mg")
            } header: {
                Text("Per 100 \(drink ? "ml" : "g")")
            } footer: {
                if kcal != nil && !per100.isConsistent {
                    Text("The calories don't match the protein, carbs and fat (\(Int(per100.atwaterKcal)) kcal from those). Check the numbers against the label.")
                        .foregroundStyle(.orange)
                }
            }
            Section {
                NumberField(label: "One serving", value: $serving, unit: drink ? "ml" : "g")
            } footer: {
                Text("Optional. Then you can log it in one tap as \"1 serving\".")
            }
            Section {
                Button("Save food") { save() }
                    .buttonStyle(PrimaryButtonStyle())
                    .disabled(!canSave)
                    .listRowBackground(Color.clear)
                    .listRowInsets(EdgeInsets())
            }
        }
        .navigationTitle("New food")
        .navigationBarTitleDisplayMode(.inline)
        .fullScreenCover(isPresented: $showCamera) {
            PhotoPicker { image in
                showCamera = false
                if let image { read(image) }
            }
            .ignoresSafeArea()
        }
    }

    private func read(_ image: UIImage) {
        reading = true
        Task {
            let lines = await LabelReader.lines(in: image)
            let r = LabelParser.parse(lines: lines)
            reading = false
            guard r.found.contains(.kcal) || r.found.count >= 3 else {
                note = "Couldn't read the table. Try again closer and straighter, or type the numbers."
                Feedback.play(.warning)
                return
            }
            kcal = r.found.contains(.kcal) ? r.per100.kcal : kcal
            if r.found.contains(.protein) { protein = r.per100.protein }
            if r.found.contains(.carbs) { carbs = r.per100.carbs }
            if r.found.contains(.sugar) { sugar = r.per100.sugar }
            if r.found.contains(.fat) { fat = r.per100.fat }
            if r.found.contains(.fiber) { fiber = r.per100.fiber }
            if r.found.contains(.sodium) { sodium = r.per100.sodium }
            if let g = r.servingGrams { serving = g }
            if r.byOrder {
                note = "Read by row order (the row names weren't readable). Check each number against the label."
            } else if !r.isComplete {
                note = "Some values weren't found. Fill in the empty ones from the label."
            } else if !per100.isConsistent {
                note = "The numbers don't add up. Check them against the label."
            } else {
                note = nil
            }
            Feedback.play(.scanned)
        }
    }

    private func save() {
        var servings: [Serving] = []
        if let g = serving, g > 0 { servings.append(Serving(name: "1 serving (\(Int(g.rounded())) \(drink ? "ml" : "g"))", grams: g)) }
        let f = Food(name: name.trimmingCharacters(in: .whitespaces),
                     nameHe: FoodSearch.isHebrew(name) ? name : nil,
                     brand: brand.isEmpty ? nil : brand, barcode: barcode.flatMap(Barcode.normalized),
                     per100: per100, servings: servings, source: .label, verified: true, isDrink: drink)
        let saved = store.saveFood(f)
        Feedback.play(.saved)
        onSaved(saved)
    }
}

// MARK: - Quick add

struct QuickAddView: View {
    let at: Date
    let done: () -> Void

    @EnvironmentObject private var store: Store
    @State private var name = ""
    @State private var kcal: Double?
    @State private var protein: Double?
    @State private var carbs: Double?
    @State private var fat: Double?

    var body: some View {
        Form {
            Section {
                TextField("What was it? (optional)", text: $name)
                NumberField(label: "Energy", value: $kcal, unit: "kcal")
                NumberField(label: "Protein", value: $protein, tint: Theme.protein)
                NumberField(label: "Carbs", value: $carbs, tint: Theme.carbs)
                NumberField(label: "Fat", value: $fat, tint: Theme.fat)
            } footer: {
                Text("Leave calories empty to work them out from the macros.")
            }
            Section {
                Button("Add") {
                    let p = protein ?? 0, c = carbs ?? 0, f = fat ?? 0
                    let n = Nutrients(kcal: kcal ?? (4 * p + 4 * c + 9 * f), protein: p, carbs: c, fat: f)
                    store.log(Entry(date: at, name: name.isEmpty ? "Quick add" : name, nutrients: n))
                    Feedback.play(.added)
                    done()
                }
                .buttonStyle(PrimaryButtonStyle())
                .disabled(kcal == nil && protein == nil && carbs == nil && fat == nil)
                .listRowBackground(Color.clear)
                .listRowInsets(EdgeInsets())
            }
        }
        .navigationTitle("Quick add")
        .navigationBarTitleDisplayMode(.inline)
    }
}

// MARK: - Edit

/// Change the amount or time of something logged, or delete it.
struct EntryEditView: View {
    let entry: Entry

    @EnvironmentObject private var store: Store
    @Environment(\.dismiss) private var dismiss
    @State private var grams: Double = 0
    @State private var time = Date()

    var body: some View {
        let food = store.food(entry.foodID)
        NavigationStack {
            ScrollView {
                VStack(spacing: 16) {
                    if let food {
                        ValueStepper(label: food.unit, value: $grams, step: grams < 50 ? 5 : 10, range: 1...3000)
                        MacroLine(n: food.per100.scaled(toGrams: grams)).font(.subheadline)
                    } else if entry.grams > 0 {
                        // An estimate from a photo: no saved food, so it scales from what was logged.
                        ValueStepper(label: "g · estimate", value: $grams, step: grams < 50 ? 5 : 10, range: 1...3000)
                        MacroLine(n: entry.scaled(toGrams: grams).nutrients).font(.subheadline)
                    } else {
                        Text("\(Int(entry.nutrients.kcal)) kcal").font(Theme.number(40))
                        MacroLine(n: entry.nutrients)
                    }
                    DatePicker("Time", selection: $time, displayedComponents: [.hourAndMinute]).card()
                    Button("Save") {
                        var e = entry
                        let cal = Calendar.current
                        let c = cal.dateComponents([.hour, .minute], from: time)
                        e.date = cal.date(bySettingHour: c.hour ?? 12, minute: c.minute ?? 0, second: 0, of: entry.date) ?? entry.date
                        if let food {
                            e.grams = grams
                            e.nutrients = food.per100.scaled(toGrams: grams)
                        } else if entry.grams > 0 {
                            e = e.scaled(toGrams: grams)
                        }
                        store.update(e)
                        Feedback.play(.saved)
                        dismiss()
                    }
                    .buttonStyle(PrimaryButtonStyle())
                    Button("Delete", role: .destructive) {
                        store.delete(entry)
                        Feedback.play(.deleted)
                        dismiss()
                    }
                    .buttonStyle(SecondaryButtonStyle())
                }
                .padding(16)
            }
            .background(Theme.canvas.ignoresSafeArea())
            .navigationTitle(entry.name)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Close") { dismiss() } } }
            .onAppear { grams = entry.grams > 0 ? entry.grams : 100; time = entry.date }
        }
    }
}
