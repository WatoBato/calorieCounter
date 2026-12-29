import Foundation

public struct MealPhoto: Sendable, Equatable, Codable {
    public enum MediaType: String, Sendable, Codable { case jpeg = "image/jpeg", png = "image/png", webp = "image/webp" }
    public let data: Data
    public let mediaType: MediaType

    public init(data: Data, mediaType: MediaType) {
        self.data = data
        self.mediaType = mediaType
    }
}

/// The plate, bowl or cup the food sits in. The app shows these as a dropdown.
public enum Vessel: String, CaseIterable, Codable, Sendable {
    case dinnerPlate, saladPlate, sidePlate, cerealBowl, ramenBowl, takeoutClamshell, ricePlasticBowl, mug, tallGlass, pintGlass

    public var title: String {
        switch self {
        case .dinnerPlate: "Dinner plate, 27 cm (10.5 in)"
        case .saladPlate: "Salad plate, 20 cm (8 in)"
        case .sidePlate: "Side plate, 16 cm (6.5 in)"
        case .cerealBowl: "Cereal bowl, 16 cm wide, holds 600 ml"
        case .ramenBowl: "Ramen bowl, 21 cm wide, holds 1200 ml"
        case .takeoutClamshell: "Takeout clamshell, 23 x 23 cm (9 x 9 in)"
        case .ricePlasticBowl: "Takeout bowl, 18 cm wide, holds 950 ml (32 oz)"
        case .mug: "Mug, holds 350 ml (12 oz)"
        case .tallGlass: "Tall glass, holds 350 ml (12 oz)"
        case .pintGlass: "Pint glass, holds 475 ml (16 oz)"
        }
    }
}

/// Everything the user gives us about one meal. Only one of `photos` and `note` is needed.
public struct MealRequest: Sendable, Equatable, Codable {
    public var photos: [MealPhoto]
    /// Free text: "from Delica in the Ferry Building", "cooked in a tablespoon of butter".
    public var note: String
    /// Where the food came from, when the user picked or typed a place or brand.
    public var place: String
    /// Free text sizes: "bowl is 18 cm wide and 6 cm deep".
    public var dimensions: String
    public var vessel: Vessel?
    /// Weight of the food alone, from a kitchen scale.
    public var knownGrams: Double?
    /// Share of what is shown that the user ate, 0 to 1.
    public var shareEaten: Double

    public init(
        photos: [MealPhoto] = [], note: String = "", place: String = "", dimensions: String = "",
        vessel: Vessel? = nil, knownGrams: Double? = nil, shareEaten: Double = 1
    ) {
        self.photos = photos
        self.note = note
        self.place = place
        self.dimensions = dimensions
        self.vessel = vessel
        self.knownGrams = knownGrams
        self.shareEaten = shareEaten
    }

    /// `knownGrams` when it can be a real weight. Text fields let "nan" and "1e19" through.
    var scaleGrams: Double? { knownGrams.flatMap { $0 > 0 && $0 < 100_000 ? $0 : nil } }

    var contextText: String {
        var lines: [String] = []
        if !place.isEmpty { lines.append("Place or brand: \(place)") }
        if !note.isEmpty { lines.append("User's note: \(note)") }
        if let vessel { lines.append("Served in: \(vessel.title)") }
        if !dimensions.isEmpty { lines.append("Sizes the user gave: \(dimensions)") }
        if let scaleGrams { lines.append("The food alone weighs \(Int(scaleGrams.rounded())) g on a scale. Item grams must add up to this.") }
        return lines.isEmpty ? "The user gave no extra details." : lines.joined(separator: "\n")
    }
}
