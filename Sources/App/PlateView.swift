import SwiftUI

/// Everything found, ready to correct: weigh a whole dish or each part, swap, remove, add, then log.
struct PlateView: View {
    @Binding var plate: Plate
    let at: Date
    let addPhoto: () -> Void
    let done: () -> Void

    @EnvironmentObject private var store: Store
    @State private var time: Date
    @State private var folded: Set<UUID> = []
    @State private var sheet: Sheet?
    @FocusState private var typing: UUID?

    private enum Sheet: Identifiable {
        case swap(PlateItem), search, scan
        var id: String {
            switch self {
            case .swap(let i): return i.id.uuidString
            case .search: return "search"
            case .scan: return "scan"
            }
        }
    }

    init(plate: Binding<Plate>, at: Date, addPhoto: @escaping () -> Void, done: @escaping () -> Void) {
        _plate = plate
        self.at = at
        self.addPhoto = addPhoto
        self.done = done
        _time = State(initialValue: at)
    }

    var body: some View {
        List {
            Section { summary }
            ForEach(plate.dishes) { d in
                Section {
                    if d.items.count > 1 {
                        dishRow(d)
                        if !folded.contains(d.id) { ForEach(d.items) { i in itemRow(i).padding(.leading, 12) } }
                    } else {
                        ForEach(d.items) { i in itemRow(i) }
                    }
                }
            }
            Section {
                Button { sheet = .search } label: { Label("Search", systemImage: "magnifyingglass") }
                Button { sheet = .scan } label: { Label("Scan a barcode", systemImage: "barcode.viewfinder") }
                Button(action: addPhoto) { Label("Another photo", systemImage: "camera") }
            } header: {
                Text("Add food")
            } footer: {
                Text("Estimate means no food in the USDA table fits, or it's frying oil, which a photo can't measure. Tap a food to change it; swipe to remove it.")
            }
            Section { DatePicker("Time", selection: $time, displayedComponents: [.hourAndMinute]) }
        }
        .scrollDismissesKeyboard(.interactively)
        .safeAreaInset(edge: .bottom) {
            Button(action: log) { Label("Log Foods", systemImage: "checkmark") }
                .buttonStyle(PrimaryButtonStyle())
                .disabled(plate.isEmpty)
                .padding(.horizontal, 16).padding(.vertical, 8)
                .background(.bar)
        }
        .toolbar {
            ToolbarItemGroup(placement: .keyboard) {
                Spacer()
                Button("Done") { typing = nil }
            }
        }
        .sheet(item: $sheet) { s in
            switch s {
            case .swap(let i):
                FoodPickerSheet(query: i.choices.isEmpty ? i.name : "", choices: i.choices.filter { $0.id != i.food.id }) { f in
                    plate.swap(i.id, for: f)
                    sheet = nil
                }
            case .search:
                FoodPickerSheet(query: "") { f in add(f) }
            case .scan:
                PlateScanSheet { f in add(f) }
            }
        }
    }

    private func add(_ f: Food) {
        plate.add(f, grams: FoodLog.usualGrams(for: f, entries: store.entries))
        Feedback.play(.added)
        sheet = nil
    }

    // MARK: Rows

    private var summary: some View {
        let n = plate.totals
        let left = store.targets(on: at).map { $0.kcal - FoodLog.totals(FoodLog.day(store.entries, at)).kcal - n.kcal }
        return VStack(spacing: 8) {
            HStack {
                BigNumber(value: "\(Int(n.kcal.rounded()))", label: "kcal")
                BigNumber(value: n.protein.macro, label: "protein").foregroundStyle(Theme.protein)
                BigNumber(value: n.carbs.macro, label: "carbs").foregroundStyle(Theme.carbs)
                BigNumber(value: n.fat.macro, label: "fat").foregroundStyle(Theme.fat)
            }
            if let left {
                Text(left >= 0 ? "Leaves \(Int(left.rounded())) kcal today" : "\(Int(-left.rounded())) kcal over today's target")
                    .font(.caption).foregroundStyle(left >= 0 ? Color.secondary : Color.orange)
            }
        }
    }

    private func dishRow(_ d: PlateDish) -> some View {
        HStack {
            Button {
                withAnimation(.snappy) { if folded.remove(d.id) == nil { folded.insert(d.id) } }
            } label: {
                HStack(spacing: 8) {
                    Image(systemName: "chevron.right").font(.caption.weight(.bold)).foregroundStyle(.secondary)
                        .rotationEffect(.degrees(folded.contains(d.id) ? 0 : 90))
                    VStack(alignment: .leading, spacing: 2) {
                        Text(d.name).font(.headline)
                        HStack(spacing: 6) {
                            Text("\(Int(d.nutrients.kcal.rounded())) kcal").font(.caption.weight(.semibold).monospacedDigit())
                            MacroLine(n: d.nutrients)
                        }
                    }
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("\(d.name), \(folded.contains(d.id) ? "show" : "hide") ingredients")
            Spacer()
            GramsField(id: d.id, grams: d.grams, unit: "g", label: "Weight of the whole dish", focus: $typing) { plate.setDishGrams(d.id, $0) }
        }
        .swipeActions {
            Button("Delete", role: .destructive) { plate.removeDish(d.id) }
            Button("Split") { plate.split(d.id) }.tint(.indigo)
        }
    }

    private func itemRow(_ i: PlateItem) -> some View {
        HStack {
            Button { sheet = .swap(i) } label: {
                VStack(alignment: .leading, spacing: 2) {
                    Text(i.name).font(.subheadline.weight(.semibold))
                    if i.isEstimate || (i.isCookingFat && !i.fatEdited) {
                        Text("Estimate").font(.caption.weight(.semibold)).foregroundStyle(.orange)
                    } else if i.food.name != i.name {
                        Text(i.food.name).font(.caption).foregroundStyle(.secondary).lineLimit(2)
                    }
                    if !i.isCookingFat, let how = i.cooking.label { Text(how).font(.caption).foregroundStyle(.secondary) }
                    HStack(spacing: 6) {
                        Text("\(Int(i.nutrients.kcal.rounded())) kcal").font(.caption.weight(.semibold).monospacedDigit())
                        MacroLine(n: i.nutrients)
                    }
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityHint("Change the food")
            Spacer()
            GramsField(id: i.id, grams: i.grams, unit: i.food.unit, label: "Weight of \(i.name)", focus: $typing) { plate.setGrams(i.id, $0) }
        }
        .swipeActions { Button("Delete", role: .destructive) { plate.remove(i.id) } }
    }

    private func log() {
        typing = nil
        let c = Calendar.current.dateComponents([.hour, .minute], from: time)
        let date = Calendar.current.date(bySettingHour: c.hour ?? 12, minute: c.minute ?? 0, second: 0, of: at) ?? at
        store.log(plate, at: date)
        Feedback.play(.added)
        done()
    }
}

/// A weight to type over. Empty or zero keeps the last weight.
private struct GramsField: View {
    let id: UUID
    let grams: Double
    let unit: String
    let label: String
    var focus: FocusState<UUID?>.Binding
    let set: (Double) -> Void

    @State private var text = ""
    /// The weight when you started typing.
    @State private var before: Double = 0

    var body: some View {
        HStack(spacing: 4) {
            TextField("0", text: $text)
                .keyboardType(.decimalPad)
                .multilineTextAlignment(.trailing)
                .font(.body.weight(.semibold).monospacedDigit())
                .focused(focus, equals: id)
                .frame(width: 58)
                .padding(.vertical, 8).padding(.horizontal, 8)
                .background(Theme.raised, in: RoundedRectangle(cornerRadius: 8))
                .accessibilityLabel(label)
            Text(unit).font(.caption).foregroundStyle(.secondary).frame(width: 18, alignment: .leading)
        }
        .onAppear { text = shown }
        .onChange(of: text) { _, t in
            guard focus.wrappedValue == id, let v = Double(t.replacingOccurrences(of: ",", with: ".")), v > 0 else { return }
            set(v)
        }
        .onChange(of: grams) { _, _ in if focus.wrappedValue != id { text = shown } }
        .onChange(of: focus.wrappedValue) { old, new in
            // Start empty so you type the weight straight away; leaving it empty puts the old one back.
            if new == id {
                before = grams
                text = ""
            } else if old == id {
                if text.isEmpty && grams != before { set(before) }
                text = text.isEmpty ? Self.show(before) : shown
            }
        }
    }

    private var shown: String { Self.show(grams) }
    private static func show(_ g: Double) -> String { g >= 20 ? String(Int(g.rounded())) : g.plain }
}

/// A barcode, or the label when the product isn't known, for the plate.
private struct PlateScanSheet: View {
    let onFood: (Food) -> Void

    @EnvironmentObject private var store: Store
    @Environment(\.dismiss) private var dismiss
    @State private var label: MissingProduct?

    private struct MissingProduct: Hashable { var barcode: String? }

    var body: some View {
        NavigationStack {
            ScanView { outcome in
                switch outcome {
                case .found(let f): onFood(store.saveFood(f))
                case .notFound(let code), .offline(let code): label = MissingProduct(barcode: code)
                }
            } onLabel: { label = MissingProduct(barcode: nil) }
            .navigationDestination(item: $label) { l in
                LabelEntryView(barcode: l.barcode) { f in onFood(store.saveFood(f)) }
            }
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } } }
        }
    }
}
