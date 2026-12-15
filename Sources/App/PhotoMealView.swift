import SwiftUI
import UIKit

extension MealScanError {
    /// What went wrong, in plain words.
    var message: String {
        switch self {
        case .badKey: return "Google didn't accept your key."
        case .dailyLimit: return "Today's free Gemini limit is used up. It resets at midnight Pacific time."
        case .busy: return "Gemini is busy right now. Try again in a moment."
        case .offline: return "No internet connection."
        case .noFood: return "No food found. Add a description, or try a closer photo."
        case .unreadable: return "Gemini's answer couldn't be read. Try again."
        case .refused(let why): return "Google refused the request: \(why)"
        }
    }
}

extension UIImage {
    /// Smaller and re-drawn, so no location or camera details go with it.
    func forUpload(longestSide: CGFloat = 1024) -> Data? {
        let scale = min(1, longestSide / max(size.width, size.height, 1))
        let target = CGSize(width: max(1, size.width * scale), height: max(1, size.height * scale))
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        return UIGraphicsImageRenderer(size: target, format: format)
            .image { _ in draw(in: CGRect(origin: .zero, size: target)) }
            .jpegData(compressionQuality: 0.8)
    }
}

// MARK: - Photo and description

/// Photo, description, then the plate: every ingredient with its weight, oil included.
struct PhotoMealView: View {
    let at: Date
    /// The on-phone version, for when there's no key or no internet.
    let onPhone: () -> Void
    let done: () -> Void

    @State private var ready = PhotoMealAccess.isReady
    @State private var image: UIImage?
    @State private var text = ""
    @State private var picking: Source?
    @State private var opened = false
    @State private var work: Task<Void, Never>?
    @State private var problem: MealScanError?
    @State private var plate = Plate()
    /// Taking another photo for a plate that already has food on it.
    @State private var addingMore = false
    @State private var confirmDiscard = false
    @FocusState private var focused: Bool

    private enum Source: Int, Identifiable { case camera, library; var id: Int { rawValue } }

    private var showsPlate: Bool { !plate.isEmpty && !addingMore }

    var body: some View {
        Group {
            if !ready {
                PhotoMealSetupView(onPhone: onPhone, done: {
                    ready = true
                    opened = true
                    // Back from changing a rejected key: the photo is still here.
                    if image == nil { picking = .camera }
                })
            } else if showsPlate {
                PlateView(plate: $plate, at: at, addPhoto: {
                    image = nil; text = ""; problem = nil
                    addingMore = true
                    picking = .camera
                }, done: done)
            } else {
                form
            }
        }
        .navigationTitle(showsPlate ? "Your plate" : "Photo meal")
        .navigationBarTitleDisplayMode(.inline)
        // A plate is easy to lose to a stray swipe, so leaving asks first.
        .navigationBarBackButtonHidden(!plate.isEmpty)
        .interactiveDismissDisabled(!plate.isEmpty || work != nil)
        .toolbar {
            if !plate.isEmpty {
                ToolbarItem(placement: .cancellationAction) {
                    Button(addingMore ? "Back to plate" : "Discard") {
                        if addingMore { cancel(); addingMore = false } else { confirmDiscard = true }
                    }
                }
            }
        }
        .confirmationDialog("Discard this plate?", isPresented: $confirmDiscard, titleVisibility: .visible) {
            Button("Discard", role: .destructive) { done() }
        }
        .fullScreenCover(item: $picking) { source in
            PhotoPicker(library: source == .library) { img in
                picking = nil
                guard let img else { return }
                image = img
                problem = nil
                focused = true
            }
            .ignoresSafeArea()
        }
        .onAppear {
            // The camera opens by itself once; closing it leaves you on this screen.
            guard ready, !opened else { return }
            opened = true
            picking = .camera
        }
        .onDisappear { if picking == nil { cancel() } }
    }

    private var form: some View {
        List {
            if let image {
                Section {
                    Image(uiImage: image).resizable().scaledToFill()
                        .frame(height: 220).frame(maxWidth: .infinity).clipped()
                        .listRowInsets(EdgeInsets())
                }
            }
            Section {
                HStack(spacing: 12) {
                    Button { picking = .camera } label: { Label(image == nil ? "Take a photo" : "Retake", systemImage: "camera") }
                    Spacer()
                    Button { picking = .library } label: { Label("Photos", systemImage: "photo") }
                }
                .buttonStyle(.borderless)
                .disabled(work != nil)
            }
            if image != nil {
                Section {
                    TextField("Schnitzel fried in oil, 200 g rice", text: $text, axis: .vertical)
                        .lineLimit(2...5)
                        .focused($focused)
                        .disabled(work != nil)
                } header: {
                    Text("Describe it")
                } footer: {
                    Text("Say what the photo can't show: how it was cooked, oil, butter, sauces, weights you know. English or Hebrew. Optional, but it helps.")
                }
                Section {
                    if work != nil {
                        HStack {
                            ProgressView()
                            Text("Finding the foods…").foregroundStyle(.secondary)
                            Spacer()
                            Button("Cancel") { cancel() }.buttonStyle(.borderless)
                        }
                    } else {
                        Button { find() } label: { Label("Find foods", systemImage: "sparkle.magnifyingglass") }
                            .buttonStyle(PrimaryButtonStyle())
                            .listRowBackground(Color.clear)
                            .listRowInsets(EdgeInsets())
                    }
                }
            }
            if let problem {
                Section {
                    Label(problem.message, systemImage: "exclamationmark.triangle.fill").foregroundStyle(.orange)
                    if problem == .badKey { Button("Change the key") { self.problem = nil; ready = false } }
                    if plate.isEmpty { Button("Use the on-phone version") { onPhone() } }
                }
            }
        }
        .scrollDismissesKeyboard(.interactively)
    }

    private func cancel() {
        work?.cancel()
        work = nil
    }

    private func find() {
        guard let image, let key = KeyStore.key else { ready = PhotoMealAccess.isReady; return }
        focused = false
        problem = nil
        let description = text
        work = Task {
            do {
                let found = try await Self.analyze(image, description, key)
                try Task.checkCancellation()
                plate.add(found)
                addingMore = false
                Feedback.play(.scanned)
            } catch {
                // Cancelled by you: nothing to say. `work` may already belong to a newer try.
                if Task.isCancelled || error is CancellationError { return }
                problem = error as? MealScanError ?? .unreadable
                Feedback.play(.warning)
            }
            work = nil
        }
    }

    /// Off the main thread: shrinking the photo and reading the food table both take a moment.
    private nonisolated static func analyze(_ image: UIImage, _ description: String, _ key: String) async throws -> Plate {
        guard let jpeg = image.forUpload() else { throw MealScanError.unreadable }
        return try await GeminiMeals(key: key, usda: .shared).analyze(jpeg: jpeg, description: description)
    }
}

// MARK: - Key and consent

/// Shown once before anything is sent, and from You to change the key.
struct PhotoMealSetupView: View {
    /// Offers the on-phone version when set.
    var onPhone: (() -> Void)?
    let done: () -> Void

    @State private var key = ""
    @State private var checking = false
    @State private var problem: String?
    @State private var hasKey = KeyStore.key != nil

    var body: some View {
        Form {
            Section {
                Label("Your photo and description go to Google's Gemini, which names the foods.", systemImage: "arrow.up.circle")
                Label("On the free plan Google may use them to improve its products, and people may look at them. Photograph only the food: no faces, papers or screens.", systemImage: "eye")
                Label("Nothing else is sent: not your name, weight or food log. Location is removed from the photo.", systemImage: "lock")
            } header: {
                Text("What gets sent")
            }
            Section {
                SecureField(hasKey ? "Saved. Paste a new one to change it" : "Paste your Gemini API key", text: $key)
                    .textInputAutocapitalization(.never).autocorrectionDisabled()
                if let problem { Text(problem).foregroundStyle(.orange) }
                Link("Get a free key from Google AI Studio", destination: URL(string: "https://aistudio.google.com/apikey")!)
                if hasKey {
                    Button("Remove key", role: .destructive) {
                        PhotoMealAccess.remove()
                        hasKey = false
                        Feedback.play(.deleted)
                    }
                }
            } header: {
                Text("Your key")
            } footer: {
                Text("Leave billing off in Google AI Studio and it can't cost anything. The key stays in this iPhone's Keychain.")
            }
            Section {
                Button { save() } label: {
                    if checking { ProgressView() } else { Text("Agree and continue") }
                }
                .buttonStyle(PrimaryButtonStyle())
                .disabled(checking || (trimmed.isEmpty && !hasKey))
                .listRowBackground(Color.clear)
                .listRowInsets(EdgeInsets())
                if let onPhone { Button("Use the on-phone version instead") { onPhone() } }
            }
        }
        .navigationTitle("Photo meals")
        .navigationBarTitleDisplayMode(.inline)
    }

    private var trimmed: String { key.trimmingCharacters(in: .whitespacesAndNewlines) }

    private func save() {
        guard let candidate = trimmed.isEmpty ? KeyStore.key : trimmed else { return }
        checking = true
        problem = nil
        Task {
            defer { checking = false }
            do {
                try await GeminiMeals(key: candidate, usda: UsdaTable(foods: [])).checkKey()
            } catch MealScanError.badKey {
                problem = "Google didn't accept this key."
                return
            } catch MealScanError.offline {
                problem = "No internet connection, so the key couldn't be checked."
                return
            } catch let e as MealScanError where e != .busy && e != .dailyLimit {
                problem = e.message
                return
            } catch {
                // Busy says nothing about the key: keep it.
            }
            guard KeyStore.save(candidate) else { problem = "The key couldn't be saved on this iPhone."; return }
            UserDefaults.standard.set(true, forKey: PhotoMealAccess.agreedKey)
            key = ""
            hasKey = true
            Feedback.play(.saved)
            done()
        }
    }
}

/// The same screen from You.
struct PhotoMealSettings: View {
    @Environment(\.dismiss) private var dismiss
    var body: some View { PhotoMealSetupView(onPhone: nil, done: { dismiss() }) }
}
