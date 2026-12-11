import XCTest
import CoreML
import ImageIO

private func half(_ values: [UInt16]) -> Data {
    Data(values.flatMap { [UInt8($0 & 0xFF), UInt8($0 >> 8)] })
}

private func json(_ s: String) -> Data { Data(s.utf8) }

final class FoodVocabTests: XCTestCase {
    func testHalfToFloat() {
        XCTAssertEqual(FoodVocab.halfToFloat(0x0000), 0)
        XCTAssertEqual(FoodVocab.halfToFloat(0x3C00), 1)
        XCTAssertEqual(FoodVocab.halfToFloat(0x3800), 0.5)
        XCTAssertEqual(FoodVocab.halfToFloat(0xC000), -2)
        XCTAssertEqual(FoodVocab.halfToFloat(0x3555), 0.333_251_95, accuracy: 1e-7)
        XCTAssertEqual(FoodVocab.halfToFloat(0x7BFF), 65504)
        XCTAssertEqual(FoodVocab.halfToFloat(0x0001), pow(2, -24))
        XCTAssertEqual(FoodVocab.halfToFloat(0x7C00), .infinity)
        XCTAssertEqual(FoodVocab.halfToFloat(0xFC00), -.infinity)
        XCTAssertTrue(FoodVocab.halfToFloat(0x7E00).isNaN)
    }

    func testLoadReadsLittleEndianRows() throws {
        let header = json(#"{"dim":2,"scale":50,"names":[{"en":"apple","he":"תפוח"},{"en":"bread"}]}"#)
        let v = try XCTUnwrap(FoodVocab.load(json: header, bin: half([0x3C00, 0x0000, 0xB800, 0x3800])))
        XCTAssertEqual(v.dim, 2)
        XCTAssertEqual(v.scale, 50)
        XCTAssertEqual(v.names, [.init(en: "apple", he: "תפוח"), .init(en: "bread", he: nil)])
        XCTAssertEqual(v.vectors, [1, 0, -0.5, 0.5])
    }

    func testLoadReadsEightBitRowsAndNormalises() throws {
        let header = json(#"{"dim":2,"bits":8,"names":[{"en":"apple"},{"en":"bread"}]}"#)
        // Row 1: (127, 0) × 0.5; row 2: (-3, 4) × 2 → (-6, 8), made length 1 → (-0.6, 0.8). Then scales 0.5 and 2.
        var bin = Data([127, 0, UInt8(bitPattern: -3), 4])
        bin.append(half([0x3800, 0x4000]))
        let v = try XCTUnwrap(FoodVocab.load(json: header, bin: bin))
        XCTAssertEqual(v.vectors[0], 1, accuracy: 1e-6)
        XCTAssertEqual(v.vectors[1], 0)
        XCTAssertEqual(v.vectors[2], -0.6, accuracy: 1e-6)
        XCTAssertEqual(v.vectors[3], 0.8, accuracy: 1e-6)
        XCTAssertNil(FoodVocab.load(json: header, bin: bin.dropLast()), "scale missing")
        XCTAssertNil(FoodVocab.load(json: json(#"{"dim":1,"bits":4,"names":[{"en":"a"}]}"#), bin: Data([1, 0])), "unknown bits")
    }

    func testLoadDefaultsScaleAndIgnoresExtraKeys() throws {
        let header = json(#"{"model":"MobileCLIP2-S2 dfndr2b","dim":1,"names":[{"en":"rice"}]}"#)
        XCTAssertEqual(FoodVocab.load(json: header, bin: half([0x3C00]))?.scale, 100)
    }

    func testLoadRejectsBadFiles() {
        let header = json(#"{"dim":2,"names":[{"en":"apple"}]}"#)
        XCTAssertNil(FoodVocab.load(json: header, bin: half([0x3C00])), "one value short")
        XCTAssertNil(FoodVocab.load(json: header, bin: half([0x3C00, 0, 0])), "one value over")
        XCTAssertNil(FoodVocab.load(json: json("{}"), bin: half([0x3C00, 0])))
        XCTAssertNil(FoodVocab.load(json: json(#"{"dim":0,"names":[]}"#), bin: Data()))
    }

    func testInitChecksShape() {
        XCTAssertNil(FoodVocab(names: [.init(en: "a")], dim: 2, vectors: [1, 0, 0]))
        XCTAssertNil(FoodVocab(names: [], dim: 2, vectors: []))
        XCTAssertNil(FoodVocab(names: [.init(en: "a")], dim: 0, vectors: []))
        XCTAssertNotNil(FoodVocab(names: [.init(en: "a")], dim: 2, vectors: [1, 0]))
    }

    func testTopRanksByCosineWithSoftmaxChances() throws {
        let s = Float(0.5).squareRoot()
        let v = try XCTUnwrap(FoodVocab(names: [.init(en: "apple"), .init(en: "bread"), .init(en: "cheese")], dim: 2,
                                        scale: 10, vectors: [1, 0, 0, 1, s, s]))
        // Length doesn't matter: the photo embedding is normalised first.
        let top = v.top([3, 1], k: 3)
        XCTAssertEqual(top.map(\.name.en), ["apple", "cheese", "bread"])
        let root10 = Float(10).squareRoot()
        let cos: [Float] = [3 / root10, (3 * s + s) / root10, 1 / root10]
        let e = cos.map { exp(10 * $0) }
        let total = e.reduce(0, +)
        XCTAssertEqual(top[0].chance, e[0] / total, accuracy: 1e-5)
        XCTAssertEqual(top[1].chance, e[1] / total, accuracy: 1e-5)
        XCTAssertEqual(top.map(\.chance).reduce(0, +), 1, accuracy: 1e-5)
        XCTAssertEqual(v.top([3, 1], k: 1).map(\.name.en), ["apple"])
    }

    func testTopIgnoresWrongLengthAndZero() throws {
        let v = try XCTUnwrap(FoodVocab(names: [.init(en: "apple")], dim: 2, vectors: [1, 0]))
        XCTAssertTrue(v.top([1, 0, 0]).isEmpty)
        XCTAssertTrue(v.top([0, 0]).isEmpty)
    }
}

/// The real files from `ml/build.py`, bundled into the tests the same way as into the app.
final class FoodModelFilesTests: XCTestCase {
    private let bundle = Bundle(for: FoodModelFilesTests.self)

    private func vocab() throws -> FoodVocab {
        let j = try XCTUnwrap(bundle.url(forResource: "food-vocab", withExtension: "json"))
        let b = try XCTUnwrap(bundle.url(forResource: "food-vocab", withExtension: "bin"))
        return try XCTUnwrap(FoodVocab.load(json: Data(contentsOf: j), bin: Data(contentsOf: b)))
    }

    func testBundledNamesLoad() throws {
        let v = try vocab()
        XCTAssertEqual(v.dim, 512)
        XCTAssertGreaterThan(v.names.count, 5000)
        XCTAssertGreaterThan(v.scale, 10)
        XCTAssertEqual(v.names.first { $0.en == "shakshuka" }?.he, "שקשוקה")
        XCTAssertNotNil(v.names.first { $0.en == "pad thai" })
        XCTAssertEqual(Set(v.names.map { $0.en.lowercased() }).count, v.names.count, "no name twice")
        for r in stride(from: 0, to: v.names.count, by: 97) {
            let row = v.vectors[(r * v.dim)..<((r + 1) * v.dim)]
            XCTAssertEqual(row.map { $0 * $0 }.reduce(0, +).squareRoot(), 1, accuracy: 0.01, v.names[r].en)
        }
    }

    /// Core ML on the simulator must give the same embedding as PyTorch did for the drawn test picture.
    func testCoreMLMatchesPyTorch() throws {
        let modelURL = try XCTUnwrap(bundle.url(forResource: "FoodCLIP", withExtension: "mlmodelc"))
        let config = MLModelConfiguration()
        config.computeUnits = .cpuOnly
        let model = try MLModel(contentsOf: modelURL, configuration: config)

        let png = try XCTUnwrap(bundle.url(forResource: "food-check", withExtension: "png"))
        let source = try XCTUnwrap(CGImageSourceCreateWithURL(png as CFURL, nil))
        let image = try XCTUnwrap(CGImageSourceCreateImageAtIndex(source, 0, nil))
        let input = try MLFeatureValue(cgImage: image, pixelsWide: 256, pixelsHigh: 256,
                                       pixelFormatType: kCVPixelFormatType_32BGRA, options: nil)
        let out = try model.prediction(from: MLDictionaryFeatureProvider(dictionary: ["image": input]))
        let array = try XCTUnwrap(out.featureValue(for: "embedding")?.multiArrayValue)
        let got = (0..<array.count).map { array[$0].floatValue }

        struct Check: Decodable { var embedding: [Float]; var top: [String] }
        let refURL = try XCTUnwrap(bundle.url(forResource: "food-check", withExtension: "json"))
        let ref = try JSONDecoder().decode(Check.self, from: Data(contentsOf: refURL))
        XCTAssertEqual(got.count, ref.embedding.count)
        let dot = zip(got, ref.embedding).map { $0 * $1 }.reduce(0, +)
        let norm = got.map { $0 * $0 }.reduce(0, +).squareRoot() * ref.embedding.map { $0 * $0 }.reduce(0, +).squareRoot()
        XCTAssertGreaterThan(dot / norm, 0.99, "Core ML and PyTorch embeddings differ")

        let top = try vocab().top(got, k: 5).map(\.name.en)
        XCTAssertTrue(top.contains(ref.top[0]), "PyTorch's best name \(ref.top[0]) not in Core ML's top 5 \(top)")
    }
}
