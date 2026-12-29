import Foundation

/// A retail barcode with a valid check digit.
public struct Barcode: Hashable, Sendable {
    public enum Kind: String, Codable, Sendable { case ean13, upcA, ean8, upcE, gtin14 }

    public let kind: Kind
    /// The digits as scanned or typed, without spaces or hyphens.
    public let digits: String
    /// The codes to look up, best first. UPC-A and UPC-E become EAN-13 with a leading 0;
    /// a GTIN-14 case code becomes the code of the item inside.
    public let lookupCodes: [String]

    public var lookupCode: String { lookupCodes[0] }

    /// Takes EAN-13, UPC-A, EAN-8, UPC-E (all 8 digits) and GTIN-14. `nil` if the length or check digit is wrong.
    public init?(_ text: String) {
        var digits: [Int] = []
        for character in text where !character.isWhitespace && character != "-" {
            guard let scalar = character.unicodeScalars.first, scalar.properties.numericType == .decimal,
                  let digit = character.wholeNumberValue
            else { return nil }
            digits.append(digit)
        }
        guard digits.contains(where: { $0 != 0 }) else { return nil }
        let plain = Barcode.string(digits)
        let isValid = Barcode.hasValidCheckDigit(digits)
        self.digits = plain

        switch digits.count {
        case 8:
            // UPC-E and EAN-8 are both 8 digits long. EAN-8 codes that start with 0 are for use inside one shop.
            let expanded = Barcode.expandUpcE(digits).map { "0" + Barcode.string($0) }
            switch (expanded, isValid) {
            case (let expanded?, true) where digits[0] != 0:
                kind = .ean8
                lookupCodes = [plain, expanded]
            case (let expanded?, _):
                kind = .upcE
                lookupCodes = [expanded, plain]
            case (nil, true):
                kind = .ean8
                lookupCodes = [plain]
            case (nil, false): return nil
            }
        case 12 where isValid:
            kind = .upcA
            lookupCodes = ["0" + plain]
        case 13 where isValid:
            kind = digits[0] == 0 ? .upcA : .ean13
            lookupCodes = [plain]
        case 14 where isValid:
            kind = .gtin14
            let item = Array(digits[1..<13])
            lookupCodes = [Barcode.string(item + [Barcode.checkDigit(for: item)]), plain]
        default: return nil
        }
    }

    /// Weights run 3, 1, 3, 1 from the right.
    static func checkDigit(for body: [Int]) -> Int {
        let sum = body.reversed().enumerated().reduce(0) { $0 + $1.element * ($1.offset.isMultiple(of: 2) ? 3 : 1) }
        return (10 - sum % 10) % 10
    }

    private static func hasValidCheckDigit(_ digits: [Int]) -> Bool {
        digits.last == checkDigit(for: digits.dropLast())
    }

    /// The 12-digit UPC-A for an 8-digit UPC-E, or `nil` if it is not a valid one.
    private static func expandUpcE(_ digits: [Int]) -> [Int]? {
        guard digits.count == 8, digits[0] <= 1 else { return nil }
        let d = Array(digits[1...6])
        let body: [Int] = switch d[5] {
        case 0, 1, 2: [d[0], d[1], d[5], 0, 0, 0, 0, d[2], d[3], d[4]]
        case 3: [d[0], d[1], d[2], 0, 0, 0, 0, 0, d[3], d[4]]
        case 4: [d[0], d[1], d[2], d[3], 0, 0, 0, 0, 0, d[4]]
        default: [d[0], d[1], d[2], d[3], d[4], 0, 0, 0, 0, d[5]]
        }
        let full = [digits[0]] + body + [digits[7]]
        return hasValidCheckDigit(full) ? full : nil
    }

    private static func string(_ digits: [Int]) -> String { digits.map(String.init).joined() }
}
