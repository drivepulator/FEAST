import SwiftUI
import VisionKit
import Vision
import UIKit

/// Live barcode scanning with the camera (VisionKit). Calls `onCode` once per new barcode.
struct BarcodeScannerView: UIViewControllerRepresentable {
    let onCode: (String) -> Void

    static var isAvailable: Bool { DataScannerViewController.isSupported && DataScannerViewController.isAvailable }

    func makeUIViewController(context: Context) -> DataScannerViewController {
        let vc = DataScannerViewController(recognizedDataTypes: [.barcode(symbologies: [.ean13, .ean8, .upce, .code128])],
                                           qualityLevel: .balanced, recognizesMultipleItems: false,
                                           isHighFrameRateTrackingEnabled: false, isHighlightingEnabled: true)
        vc.delegate = context.coordinator
        try? vc.startScanning()
        return vc
    }

    func updateUIViewController(_ vc: DataScannerViewController, context: Context) {
        if !vc.isScanning { try? vc.startScanning() }
    }

    static func dismantleUIViewController(_ vc: DataScannerViewController, coordinator: Coordinator) {
        vc.stopScanning()
    }

    func makeCoordinator() -> Coordinator { Coordinator(onCode: onCode) }

    final class Coordinator: NSObject, DataScannerViewControllerDelegate {
        let onCode: (String) -> Void
        private var last: String?
        init(onCode: @escaping (String) -> Void) { self.onCode = onCode }

        func dataScanner(_ dataScanner: DataScannerViewController, didAdd addedItems: [RecognizedItem], allItems: [RecognizedItem]) {
            for item in addedItems {
                if case .barcode(let b) = item, let code = b.payloadStringValue, code != last {
                    last = code
                    onCode(code)
                    return
                }
            }
        }
    }
}

/// Takes one photo with the camera (or picks one when there's no camera).
struct PhotoPicker: UIViewControllerRepresentable {
    /// Pick from your photos even when there's a camera.
    var library = false
    let onImage: (UIImage?) -> Void

    func makeUIViewController(context: Context) -> UIImagePickerController {
        let p = UIImagePickerController()
        p.sourceType = !library && UIImagePickerController.isSourceTypeAvailable(.camera) ? .camera : .photoLibrary
        p.delegate = context.coordinator
        return p
    }

    func updateUIViewController(_ uiViewController: UIImagePickerController, context: Context) {}

    func makeCoordinator() -> Coordinator { Coordinator(onImage: onImage) }

    final class Coordinator: NSObject, UIImagePickerControllerDelegate, UINavigationControllerDelegate {
        let onImage: (UIImage?) -> Void
        init(onImage: @escaping (UIImage?) -> Void) { self.onImage = onImage }

        func imagePickerController(_ picker: UIImagePickerController, didFinishPickingMediaWithInfo info: [UIImagePickerController.InfoKey: Any]) {
            onImage(info[.originalImage] as? UIImage)
        }

        func imagePickerControllerDidCancel(_ picker: UIImagePickerController) { onImage(nil) }
    }
}

/// Reads the text on a label photo, on the phone (Vision). Returns lines top to bottom.
enum LabelReader {
    static func lines(in image: UIImage) async -> [String] {
        guard let cg = image.cgImage else { return [] }
        let orientation = CGImagePropertyOrientation(image.imageOrientation)
        return await withCheckedContinuation { cont in
            let request = VNRecognizeTextRequest { req, _ in
                let obs = (req.results as? [VNRecognizedTextObservation]) ?? []
                cont.resume(returning: group(obs))
            }
            request.recognitionLevel = .accurate
            request.usesLanguageCorrection = false
            // Hebrew where this phone supports it, English always.
            let supported = (try? request.supportedRecognitionLanguages()) ?? []
            request.recognitionLanguages = ["he-IL", "he", "en-US"].filter { supported.contains($0) }
            DispatchQueue.global(qos: .userInitiated).async {
                do {
                    try VNImageRequestHandler(cgImage: cg, orientation: orientation).perform([request])
                } catch {
                    cont.resume(returning: [])
                }
            }
        }
    }

    /// Joins the words that sit on the same row of the table into one line.
    private static func group(_ obs: [VNRecognizedTextObservation]) -> [String] {
        let items = obs.compactMap { o -> (CGRect, String)? in
            guard let t = o.topCandidates(1).first?.string else { return nil }
            return (o.boundingBox, t)
        }
        // Vision's y runs bottom to top.
        let sorted = items.sorted { $0.0.midY > $1.0.midY }
        var rows: [[(CGRect, String)]] = []
        for item in sorted {
            if let last = rows.last?.first, abs(last.0.midY - item.0.midY) < max(last.0.height, item.0.height) * 0.6 {
                rows[rows.count - 1].append(item)
            } else {
                rows.append([item])
            }
        }
        // Within a row: right to left on Hebrew labels (name on the right, then the per-100 g column),
        // left to right on English ones. Either way the per-100 g figure comes first after the name.
        // With no readable row names at all, assume an Israeli (right-to-left) table.
        let hebrew = items.contains { FoodSearch.isHebrew($0.1) }
        let english = items.contains { LabelParser.match($0.1.lowercased()) != nil }
        let rtl = hebrew || !english
        return rows.map { row in
            row.sorted { rtl ? $0.0.minX > $1.0.minX : $0.0.minX < $1.0.minX }.map(\.1).joined(separator: " ")
        }
    }
}

extension CGImagePropertyOrientation {
    init(_ o: UIImage.Orientation) {
        switch o {
        case .up: self = .up
        case .down: self = .down
        case .left: self = .left
        case .right: self = .right
        case .upMirrored: self = .upMirrored
        case .downMirrored: self = .downMirrored
        case .leftMirrored: self = .leftMirrored
        case .rightMirrored: self = .rightMirrored
        @unknown default: self = .up
        }
    }
}
