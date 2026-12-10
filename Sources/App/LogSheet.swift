import SwiftUI

/// The + sheet: scan, search, or one tap on something you've had before.
struct LogSheet: View {
    let at: Date

    enum Route: Hashable {
        case scan
        case food(Food)
        case label(barcode: String?)
        case quickAdd
    }

    @EnvironmentObject private var store: Store
    @Environment(\.dismiss) private var dismiss
    @State private var path: [Route] = []
    @State private var query = ""
    @State private var online: [Food] = []
    @State private var searching = false

    var body: some View {
        NavigationStack(path: $path) {
            List {
                if query.trimmingCharacters(in: .whitespaces).isEmpty {
                    startSection
                    recentSection
                } else {
                    resultsSections
                }
            }
            .listStyle(.insetGrouped)
            .scrollContentBackground(.hidden)
            .background(Theme.canvas.ignoresSafeArea())
            .searchable(text: $query, placement: .navigationBarDrawer(displayMode: .always), prompt: "Search foods · חיפוש")
            .task(id: query) { await searchOnline() }
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Close") { dismiss() } } }
            .navigationDestination(for: Route.self) { r in
                switch r {
                case .scan:
                    ScanView { outcome in
                        switch outcome {
                        case .found(let f): path = [.food(f)]
                        case .notFound(let code), .offline(let code): path = [.label(barcode: code)]
                        }
                    } onLabel: { path = [.label(barcode: nil)] }
                case .food(let f):
                    FoodAmountView(food: f, at: at) { dismiss() }
                case .label(let code):
                    LabelEntryView(barcode: code) { f in path = [.food(f)] }
                case .quickAdd:
                    QuickAddView(at: at) { dismiss() }
                }
            }
        }
    }

    private var title: String {
        Calendar.current.isDate(at, equalTo: Date(), toGranularity: .minute) || abs(at.timeIntervalSinceNow) < 120
            ? "Log food" : "Log at \(at.clock)"
    }

    // MARK: Start

    private var startSection: some View {
        Section {
            NavigationLink(value: Route.scan) {
                Label {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Scan a barcode").font(.headline)
                        Text("Any packaged food").font(.caption).foregroundStyle(.secondary)
                    }
                } icon: {
                    Image(systemName: "barcode.viewfinder").font(.title2).foregroundStyle(Theme.accent)
                }
                .padding(.vertical, 6)
            }
            NavigationLink(value: Route.label(barcode: nil)) {
                Label("Photo of the nutrition label", systemImage: "camera.viewfinder")
            }
            NavigationLink(value: Route.quickAdd) {
                Label("Quick add calories", systemImage: "bolt.fill")
            }
        }
    }

    private var recentSection: some View {
        let recent = FoodLog.recent(store.entries).compactMap { r in store.food(r.foodID).map { ($0, r.grams) } }
        return Group {
            if recent.isEmpty {
                Section("Basics") {
                    ForEach(BuiltinFoods.all.prefix(12)) { f in foodRow(f) }
                }
            } else {
                Section {
                    ForEach(Array(recent.enumerated()), id: \.offset) { _, item in
                        foodRow(item.0, oneTapGrams: item.1)
                    }
                } header: {
                    Text("Recent")
                } footer: {
                    Text("Tap + to have the same again. Tap the name to change the amount.")
                }
            }
        }
    }

    // MARK: Search

    @ViewBuilder
    private var resultsSections: some View {
        let local = FoodSearch.search(store.allFoods, query: query, uses: FoodLog.uses(store.entries))
        if !local.isEmpty {
            Section("Your foods and basics") {
                ForEach(local) { f in foodRow(f) }
            }
        }
        Section {
            if searching && online.isEmpty {
                HStack { ProgressView(); Text("Searching Open Food Facts…").foregroundStyle(.secondary) }
            }
            ForEach(online) { f in foodRow(f) }
            if !searching && online.isEmpty && local.isEmpty {
                Text("Nothing found. Scan the barcode or photograph the label.").foregroundStyle(.secondary)
            }
        } header: {
            Text("Open Food Facts")
        }
    }

    private func searchOnline() async {
        let q = query
        online = []
        guard q.trimmingCharacters(in: .whitespaces).count >= 2 else { searching = false; return }
        searching = true
        try? await Task.sleep(for: .milliseconds(450))
        guard !Task.isCancelled, q == query else { return }
        let found = await FoodLookup.search(q)
        guard !Task.isCancelled, q == query else { return }
        let have = Set(store.foods.compactMap(\.barcode))
        online = found.filter { $0.barcode.map { !have.contains($0) } ?? true }
        searching = false
    }

    private func foodRow(_ f: Food, oneTapGrams: Double? = nil) -> some View {
        HStack {
            NavigationLink(value: Route.food(f)) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(f.displayName).font(.subheadline.weight(.semibold)).lineLimit(2)
                    HStack(spacing: 6) {
                        Text("\(Int(f.per100.kcal.rounded())) kcal / 100 \(f.unit)").font(.caption).foregroundStyle(.secondary)
                        if let he = f.nameHe, FoodSearch.isHebrew(query) || f.name != he {
                            Text(he).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                        }
                    }
                }
            }
            if let g = oneTapGrams {
                Button {
                    store.log(Entry(date: at, food: f, grams: g))
                    Feedback.play(.added)
                    dismiss()
                } label: {
                    Image(systemName: "plus.circle.fill").font(.title2).foregroundStyle(Theme.accent)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Have \(f.name) again, \(Int(g)) \(f.unit)")
            }
        }
    }
}

// MARK: - Scan

/// The camera, scanning barcodes. Looks the code up and hands back the result.
struct ScanView: View {
    let onResult: (FoodLookup.Outcome) -> Void
    let onLabel: () -> Void

    @EnvironmentObject private var store: Store
    @State private var looking: String?
    @State private var typed = ""

    var body: some View {
        VStack(spacing: 0) {
            if BarcodeScannerView.isAvailable {
                BarcodeScannerView { code in
                    guard looking == nil else { return }
                    Feedback.play(.scanned)
                    lookup(code)
                }
                .overlay {
                    if let code = looking {
                        VStack(spacing: 10) {
                            ProgressView().controlSize(.large)
                            Text("Looking up \(code)…").font(.subheadline.weight(.semibold))
                        }
                        .padding(20)
                        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 18))
                    }
                }
                .ignoresSafeArea(edges: .bottom)
            } else {
                VStack(spacing: 12) {
                    Image(systemName: "barcode").font(.system(size: 48)).foregroundStyle(.secondary)
                    Text("The camera scanner isn't available on this phone. Type the barcode instead.")
                        .multilineTextAlignment(.center).foregroundStyle(.secondary)
                    TextField("Barcode number", text: $typed).keyboardType(.numberPad)
                        .textFieldStyle(.roundedBorder).frame(maxWidth: 260)
                    Button("Look up") { lookup(typed) }.buttonStyle(PrimaryButtonStyle()).frame(maxWidth: 260)
                        .disabled(Barcode.normalized(typed) == nil)
                }
                .padding(24)
                .frame(maxHeight: .infinity)
            }
            Button { onLabel() } label: { Label("No barcode? Photograph the label", systemImage: "camera.viewfinder") }
                .font(.subheadline.weight(.semibold))
                .frame(maxWidth: .infinity, minHeight: 52)
                .background(.bar)
        }
        .navigationTitle("Scan")
        .navigationBarTitleDisplayMode(.inline)
    }

    private func lookup(_ code: String) {
        looking = code
        Task {
            let r = await FoodLookup.barcode(code, store: store)
            looking = nil
            if case .found = r { Feedback.play(.saved) } else { Feedback.play(.warning) }
            onResult(r)
        }
    }
}
