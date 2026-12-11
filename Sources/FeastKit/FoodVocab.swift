import Foundation

/// The list of foods the photo model can name, each stored as a text embedding made on a computer by
/// `ml/build.py` (see `ml/README.md`). On the phone a photo becomes an image embedding, and the closest
/// names are the guesses. A new food only needs its name added to the list and the list rebuilt.
///
/// Files (in the app bundle): `food-vocab.json` = `{"dim": 512, "scale": 100, "names": [{"en": …, "he": …}]}`,
/// `food-vocab.bin` = the vectors, row after row, float16 little-endian, each of length 1.
struct FoodVocab {
    struct Name: Codable, Equatable {
        var en: String
        var he: String?
    }

    struct Header: Codable {
        var dim: Int
        /// The model's logit scale (CLIP's learned temperature), for turning similarities into chances.
        var scale: Float?
        var names: [Name]
    }

    let names: [Name]
    let dim: Int
    let scale: Float
    /// Row-major, `names.count × dim`.
    let vectors: [Float]

    init?(names: [Name], dim: Int, scale: Float = 100, vectors: [Float]) {
        guard dim > 0, !names.isEmpty, vectors.count == names.count * dim else { return nil }
        self.names = names
        self.dim = dim
        self.scale = scale
        self.vectors = vectors
    }

    static func load(json: Data, bin: Data) -> FoodVocab? {
        guard let h = try? JSONDecoder().decode(Header.self, from: json), bin.count == h.names.count * h.dim * 2 else { return nil }
        var out = [Float](repeating: 0, count: h.names.count * h.dim)
        bin.withUnsafeBytes { raw in
            for i in 0..<out.count {
                let bits = UInt16(raw[2 * i]) | UInt16(raw[2 * i + 1]) << 8
                out[i] = halfToFloat(bits)
            }
        }
        return FoodVocab(names: h.names, dim: h.dim, scale: h.scale ?? 100, vectors: out)
    }

    /// The `k` closest names with their chance (a softmax over the whole list), best first.
    func top(_ embedding: [Float], k: Int = 5) -> [(name: Name, chance: Float)] {
        guard embedding.count == dim else { return [] }
        let norm = sqrt(embedding.map { $0 * $0 }.reduce(0, +))
        guard norm > 0 else { return [] }
        let e = embedding.map { $0 / norm }
        var scores = [Float](repeating: 0, count: names.count)
        for r in 0..<names.count {
            var s: Float = 0
            let base = r * dim
            for c in 0..<dim { s += vectors[base + c] * e[c] }
            scores[r] = s * scale
        }
        let maxScore = scores.max() ?? 0
        let total = scores.map { exp($0 - maxScore) }.reduce(0, +)
        return scores.indices.sorted { scores[$0] > scores[$1] }.prefix(k)
            .map { (names[$0], exp(scores[$0] - maxScore) / total) }
    }

    /// IEEE 754 half precision to Float, without relying on `Float16` (missing on Intel Macs).
    static func halfToFloat(_ h: UInt16) -> Float {
        let sign: Float = (h & 0x8000) != 0 ? -1 : 1
        let exponent = Int((h >> 10) & 0x1F)
        let fraction = Float(h & 0x3FF)
        switch exponent {
        case 0: return sign * fraction * pow(2, -24)
        case 31: return fraction == 0 ? sign * .infinity : .nan
        default: return sign * (1 + fraction / 1024) * pow(2, Float(exponent - 15))
        }
    }
}
