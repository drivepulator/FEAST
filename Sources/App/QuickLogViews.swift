import SwiftUI
import Vision
import CoreML
import UIKit

// MARK: - Photo of your food

/// Recognises the food in a photo, on the phone (nothing is uploaded). When FEAST ships with its own
/// food model (`FoodCLIP.mlmodelc` plus `food-vocab.json` / `.bin`, made by `ml/build.py`) the photo is
/// matched against thousands of food names; without it, Apple's built-in image classifier is used.
/// It suggests what the food is; you pick the match and set the amount.
enum FoodClassifier {
    /// Search words for the likely foods, best first.
    static func guesses(in image: UIImage) async -> [String] {
        if let model = FoodModel.shared {
            let top = await model.top(in: image)
            if !top.isEmpty { return top }
        }
        return PhotoLabels.queries(await labels(in: image))
    }

    static func labels(in image: UIImage) async -> [(identifier: String, confidence: Float)] {
        guard let cg = image.cgImage else { return [] }
        let orientation = CGImagePropertyOrientation(image.imageOrientation)
        return await withCheckedContinuation { cont in
            DispatchQueue.global(qos: .userInitiated).async {
                let request = VNClassifyImageRequest()
                let handler = VNImageRequestHandler(cgImage: cg, orientation: orientation)
                do {
                    try handler.perform([request])
                    let out = (request.results ?? []).map { ($0.identifier, $0.confidence) }
                    cont.resume(returning: out)
                } catch {
                    cont.resume(returning: [])
                }
            }
        }
    }
}

/// FEAST's own food model: an image encoder (MobileCLIP, converted to Core ML) and the food-name list.
/// Loaded on first use and kept; a photo takes a few hundredths of a second on the Neural Engine.
final class FoodModel {
    static let shared: FoodModel? = FoodModel()

    private let model: VNCoreMLModel
    private let vocab: FoodVocab

    private init?() {
        guard let modelURL = Bundle.main.url(forResource: "FoodCLIP", withExtension: "mlmodelc"),
              let jsonURL = Bundle.main.url(forResource: "food-vocab", withExtension: "json"),
              let binURL = Bundle.main.url(forResource: "food-vocab", withExtension: "bin"),
              let json = try? Data(contentsOf: jsonURL), let bin = try? Data(contentsOf: binURL),
              let vocab = FoodVocab.load(json: json, bin: bin),
              let ml = try? MLModel(contentsOf: modelURL),
              let model = try? VNCoreMLModel(for: ml) else { return nil }
        self.model = model
        self.vocab = vocab
    }

    func top(in image: UIImage, k: Int = 5) async -> [String] {
        guard let cg = image.cgImage else { return [] }
        let orientation = CGImagePropertyOrientation(image.imageOrientation)
        let embedding: [Float] = await withCheckedContinuation { cont in
            DispatchQueue.global(qos: .userInitiated).async {
                let request = VNCoreMLRequest(model: self.model)
                request.imageCropAndScaleOption = .centerCrop
                let handler = VNImageRequestHandler(cgImage: cg, orientation: orientation)
                do {
                    try handler.perform([request])
                    guard let array = (request.results?.first as? VNCoreMLFeatureValueObservation)?.featureValue.multiArrayValue else {
                        cont.resume(returning: []); return
                    }
                    cont.resume(returning: (0..<array.count).map { array[$0].floatValue })
                } catch {
                    cont.resume(returning: [])
                }
            }
        }
        // Keep guesses that have a real chance; the best one always shows.
        let ranked = vocab.top(embedding, k: k)
        return ranked.enumerated().filter { $0.offset == 0 || $0.element.chance >= 0.03 }.map { $0.element.name.en }
    }
}

struct FoodPhotoView: View {
    let onPick: (Food) -> Void

    @EnvironmentObject private var store: Store
    @State private var image: UIImage?
    @State private var showCamera = true
    @State private var guesses: [String] = []
    @State private var thinking = false
    @State private var chosen: String?
    @State private var online: [Food] = []
    @State private var searching = false

    var body: some View {
        List {
            if let image {
                Section {
                    Image(uiImage: image).resizable().scaledToFill()
                        .frame(height: 180).frame(maxWidth: .infinity).clipped()
                        .listRowInsets(EdgeInsets())
                }
            }
            if thinking {
                Section { HStack { ProgressView(); Text("Looking at your photo…").foregroundStyle(.secondary) } }
            } else if image != nil {
                Section {
                    if guesses.isEmpty {
                        Text("Couldn't tell what this is. Search for it instead, or try a closer photo.").foregroundStyle(.secondary)
                    } else {
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 8) {
                                ForEach(guesses, id: \.self) { g in
                                    Button { choose(g) } label: {
                                        Text(g.capitalized).font(.subheadline.weight(.semibold))
                                            .padding(.horizontal, 14).frame(height: 36)
                                            .background(chosen == g ? Theme.accent : Theme.raised, in: Capsule())
                                            .foregroundStyle(chosen == g ? Color.white : Color.primary)
                                    }
                                    .buttonStyle(.plain)
                                }
                            }
                            .padding(.vertical, 4)
                        }
                    }
                } header: {
                    Text("Looks like")
                } footer: {
                    Text("Recognised on your phone; the photo isn't sent anywhere. It can't weigh food, so you set the amount next.")
                }
                if let chosen {
                    let local = FoodSearch.search(store.allFoods, query: Describe.singular(chosen), uses: FoodLog.uses(store.entries), limit: 6)
                    Section("Matches") {
                        ForEach(local) { f in row(f) }
                        if searching { HStack { ProgressView(); Text("Searching Open Food Facts…").foregroundStyle(.secondary) } }
                        ForEach(online) { f in row(f) }
                        if local.isEmpty && online.isEmpty && !searching {
                            Text("No match. Close this and search by name.").foregroundStyle(.secondary)
                        }
                    }
                }
                Section {
                    Button { showCamera = true } label: { Label("Take another photo", systemImage: "camera") }
                }
            } else {
                Section {
                    Button { showCamera = true } label: { Label("Take a photo", systemImage: "camera") }
                } footer: {
                    Text("FEAST recognises the food on your phone and finds it in your foods and Open Food Facts.")
                }
            }
        }
        .navigationTitle("Photo of your food")
        .navigationBarTitleDisplayMode(.inline)
        .fullScreenCover(isPresented: $showCamera) {
            PhotoPicker { img in
                showCamera = false
                guard let img else { return }
                image = img
                Task { await classify(img) }
            }
            .ignoresSafeArea()
        }
    }

    private func row(_ f: Food) -> some View {
        Button { onPick(f) } label: {
            VStack(alignment: .leading, spacing: 2) {
                Text(f.displayName).font(.subheadline.weight(.semibold)).foregroundStyle(.primary)
                Text("\(Int(f.per100.kcal.rounded())) kcal / 100 \(f.unit)").font(.caption).foregroundStyle(.secondary)
            }
        }
    }

    private func classify(_ img: UIImage) async {
        thinking = true
        chosen = nil
        online = []
        guesses = await FoodClassifier.guesses(in: img)
        thinking = false
        if let first = guesses.first { choose(first) }
        Feedback.play(guesses.isEmpty ? .warning : .scanned)
    }

    private func choose(_ g: String) {
        chosen = g
        online = []
        searching = true
        Task {
            let found = await FoodLookup.search(g)
            guard chosen == g else { return }
            online = Array(found.prefix(6))
            searching = false
        }
    }
}

// MARK: - Type what you ate

/// "200 g rice, 2 eggs, chicken breast 150g": each item matched to your foods and the basics, shown
/// to check (tap to change the food, ± for the amount), then added together.
struct DescribeView: View {
    let at: Date
    let done: () -> Void

    @EnvironmentObject private var store: Store
    @State private var text = ""
    @State private var items: [Item] = []
    @State private var changing: Int?
    @FocusState private var focused: Bool

    struct Item: Identifiable {
        let id = UUID()
        var line: Describe.Line
        var food: Food?
        var grams: Double
    }

    var body: some View {
        List {
            Section {
                TextField("200 g rice, 2 eggs, chicken breast 150 g", text: $text, axis: .vertical)
                    .lineLimit(2...5)
                    .focused($focused)
                    .onChange(of: text) { _, t in match(t) }
            } footer: {
                Text("Separate foods with commas. Amounts in g or ml, or a count (2 eggs). English or Hebrew.")
            }
            if !items.isEmpty {
                Section("Check") {
                    ForEach($items) { $item in
                        itemRow($item)
                    }
                }
                Section {
                    let total = Nutrients.sum(items.compactMap { i in i.food.map { $0.per100.scaled(toGrams: i.grams) } })
                    HStack {
                        BigNumber(value: "\(Int(total.kcal.rounded()))", label: "kcal")
                        BigNumber(value: total.protein.macro, label: "protein").foregroundStyle(Theme.protein)
                        BigNumber(value: total.carbs.macro, label: "carbs").foregroundStyle(Theme.carbs)
                        BigNumber(value: total.fat.macro, label: "fat").foregroundStyle(Theme.fat)
                    }
                    Button {
                        let list = items.compactMap { i in i.food.map { Entry(date: at, food: $0, grams: i.grams) } }
                        store.log(list)
                        Feedback.play(.added)
                        done()
                    } label: {
                        Label("Add \(items.filter { $0.food != nil }.count) foods", systemImage: "plus")
                    }
                    .buttonStyle(PrimaryButtonStyle())
                    .disabled(!items.contains { $0.food != nil })
                    .listRowBackground(Color.clear)
                    .listRowInsets(EdgeInsets())
                }
            }
        }
        .navigationTitle("Type what you ate")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear { focused = true }
        .sheet(item: Binding(get: { changing.map { IndexBox(index: $0) } }, set: { changing = $0?.index })) { box in
            FoodPickerSheet(query: items[box.index].line.name) { f in
                items[box.index].food = f
                if items[box.index].line.grams == nil {
                    items[box.index].grams = items[box.index].line.count.map { $0 * (f.servings.first?.grams ?? 100) }
                        ?? FoodLog.usualGrams(for: f, entries: store.entries)
                }
                changing = nil
            }
        }
    }

    private struct IndexBox: Identifiable { let index: Int; var id: Int { index } }

    private func itemRow(_ item: Binding<Item>) -> some View {
        let i = item.wrappedValue
        let index = items.firstIndex { $0.id == i.id } ?? 0
        return VStack(alignment: .leading, spacing: 6) {
            Button { changing = index } label: {
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(i.food?.displayName ?? "No match for \"\(i.line.name)\"")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(i.food == nil ? Color.orange : Color.primary)
                        Text("“\(i.line.text)” · tap to change").font(.caption).foregroundStyle(.secondary)
                    }
                    Spacer()
                    if let f = i.food {
                        Text("\(Int(f.per100.scaled(toGrams: i.grams).kcal.rounded()))").font(.subheadline.weight(.bold).monospacedDigit())
                    }
                }
            }
            .buttonStyle(.plain)
            if let f = i.food {
                Stepper("\(Int(i.grams.rounded())) \(f.unit)", value: item.grams, in: 1...3000, step: i.grams < 50 ? 5 : 10)
                    .font(.subheadline.monospacedDigit())
            }
        }
        .padding(.vertical, 2)
    }

    private func match(_ t: String) {
        let foods = store.allFoods
        let uses = FoodLog.uses(store.entries)
        let old = items
        items = Describe.lines(t).enumerated().map { n, line in
            // Keep a food you picked by hand while you're still typing.
            if n < old.count, old[n].line.name == line.name, old[n].line.grams == line.grams, old[n].line.count == line.count { return old[n] }
            let m = Describe.match(line, foods: foods, uses: uses, entries: store.entries)
            return Item(line: line, food: m?.food, grams: m?.grams ?? line.grams ?? 100)
        }
    }
}

/// Search your foods, the basics and Open Food Facts, and pick one.
struct FoodPickerSheet: View {
    @State var query: String
    /// Likely foods, shown until you type.
    var choices: [Food] = []
    let onPick: (Food) -> Void

    @EnvironmentObject private var store: Store
    @Environment(\.dismiss) private var dismiss
    @State private var online: [Food] = []
    @State private var usda: [Food] = []

    var body: some View {
        NavigationStack {
            List {
                if query.isEmpty && !choices.isEmpty {
                    Section("Close matches") { ForEach(choices) { f in row(f) } }
                }
                let local = FoodSearch.search(store.allFoods, query: Describe.singular(query), uses: FoodLog.uses(store.entries))
                if !local.isEmpty {
                    Section("Your foods and basics") { ForEach(local) { f in row(f) } }
                }
                if !usda.isEmpty {
                    Section("USDA foods") { ForEach(usda) { f in row(f) } }
                }
                if !online.isEmpty {
                    Section("Open Food Facts") { ForEach(online) { f in row(f) } }
                }
            }
            .searchable(text: $query, placement: .navigationBarDrawer(displayMode: .always))
            .task(id: query) {
                try? await Task.sleep(for: .milliseconds(450))
                guard !Task.isCancelled else { return }
                guard query.count >= 2 else { usda = []; online = []; return }
                let q = query, mine = Set(store.foods.map(\.id))
                let table = await Task.detached { UsdaTable.shared.search(q) }.value
                guard !Task.isCancelled else { return }
                usda = table.filter { !mine.contains($0.id) }
                let found = await FoodLookup.search(q)
                guard !Task.isCancelled else { return }
                online = found
            }
            .navigationTitle("Pick a food")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } } }
        }
    }

    private func row(_ f: Food) -> some View {
        Button {
            onPick(f.source == .builtin ? f : store.saveFood(f))
        } label: {
            VStack(alignment: .leading, spacing: 2) {
                Text(f.displayName).font(.subheadline.weight(.semibold)).foregroundStyle(.primary)
                Text("\(Int(f.per100.kcal.rounded())) kcal, \(f.per100.fat.macro) g fat / 100 \(f.unit)").font(.caption).foregroundStyle(.secondary)
            }
        }
    }
}
