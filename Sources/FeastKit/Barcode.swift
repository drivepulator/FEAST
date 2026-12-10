import Foundation

/// Retail barcodes (GTIN-8, UPC-A, EAN-13, GTIN-14). Israeli products start with 729.
enum Barcode {
    /// Digits only, checked, in the form databases use: UPC-A (12 digits) becomes EAN-13 with a
    /// leading zero, and a GTIN-14 with a leading zero becomes EAN-13. Nil if it isn't a valid code.
    static func normalized(_ raw: String) -> String? {
        let digits = raw.filter(\.isNumber)
        guard [8, 12, 13, 14].contains(digits.count), isValid(digits) else { return nil }
        if digits.count == 12 { return "0" + digits }
        if digits.count == 14, digits.first == "0" { return String(digits.dropFirst()) }
        return digits
    }

    /// GS1 check digit: from the right, weights 3, 1, 3, 1… on the digits before the check digit.
    static func isValid(_ digits: String) -> Bool {
        let d = digits.compactMap(\.wholeNumberValue)
        guard d.count == digits.count, d.count >= 8, let check = d.last else { return false }
        var sum = 0
        for (i, n) in d.dropLast().reversed().enumerated() { sum += n * (i % 2 == 0 ? 3 : 1) }
        return (10 - sum % 10) % 10 == check
    }

    /// Codes to try in a database: the code itself, and the UPC-A form of a US product that has a leading zero.
    static func lookupKeys(_ code: String) -> [String] {
        var keys = [code]
        if code.count == 13, code.first == "0" { keys.append(String(code.dropFirst())) }
        return keys
    }

    static func isIsraeli(_ code: String) -> Bool { code.count == 13 && code.hasPrefix("729") }
}
