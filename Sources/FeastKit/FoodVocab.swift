import Foundation

/// The list of foods the photo model can name, each stored as a text embedding made on a computer by
/// `ml/build.py` (see `ml/README.md`). On the phone a photo becomes an image embedding, and the closest
/// names are the guesses. A new food only needs its name added to the list and the list rebuilt.
///
/// Files (in the app bundle): `food-vocab.json` = `{"dim": 512, "scale": 100, "bits": 8, "names": [{"en": …, "he": …}]}`,
/// `food-vocab.bin` = the vectors, row after row. `bits` 16 (or missing): float16 little-endian, each row of
/// length 1. `bits` 8: one signed byte per value (each row scaled to its largest value), then one float16
/// scale per row; rows are made length 1 again on load.
struct FoodVocab {
    struct Name: Codable, Equatable {
        var en: String
        var he: String?
    }

    struct Header: Codable {
        var dim: Int
        /// The model's logit scale (CLIP's learned temperature), for turning similarities into chances.
        var scale: Float?
        /// 16 (float16, the default) or 8 (int8 with a float16 scale per row).
        var bits: Int?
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
        guard let h = try? JSONDecoder().decode(Header.self, from: json) else { return nil }
        let rows = h.names.count, count = rows * h.dim
        var out = [Float](repeating: 0, count: count)
        switch h.bits ?? 16 {
        case 16:
            guard bin.count == count * 2 else { return nil }
            bin.withUnsafeBytes { raw in
                for i in 0..<count { out[i] = halfToFloat(UInt16(raw[2 * i]) | UInt16(raw[2 * i + 1]) << 8) }
            }
        case 8:
            guard bin.count == count + rows * 2 else { return nil }
            bin.withUnsafeBytes { raw in
                for r in 0..<rows {
                    let at = count + 2 * r
                    let scale = halfToFloat(UInt16(raw[at]) | UInt16(raw[at + 1]) << 8)
                    var sum: Float = 0
                    for c in 0..<h.dim {
                        let v = Float(Int8(bitPattern: raw[r * h.dim + c])) * scale
                        out[r * h.dim + c] = v
                        sum += v * v
                    }
                    let norm = sum.squareRoot()
                    if norm > 0 { for c in 0..<h.dim { out[r * h.dim + c] /= norm } }
                }
            }
        default:
            return nil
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
