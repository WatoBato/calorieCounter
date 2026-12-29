import Foundation

/// One drink of water.
public struct Water: Codable, Equatable, Identifiable, Sendable {
    public let id: UUID
    public let date: Date
    /// The day where the user was, so later travel cannot move it.
    public let day: StreakTracker.Day
    public var ml: Double

    public init(id: UUID = UUID(), date: Date, ml: Double, calendar: Calendar) {
        self.id = id
        self.date = date
        day = StreakTracker.Day(date, calendar: calendar)
        self.ml = ml
    }

    public var flOz: Double { Self.flOz(ml: ml) }

    /// US fluid ounce.
    public static let mlPerFlOz = 29.5735295625
    public static func flOz(ml: Double) -> Double { ml / mlPerFlOz }
    public static func ml(flOz: Double) -> Double { flOz * mlPerFlOz }

    public enum Preset: String, CaseIterable, Identifiable, Sendable {
        case cup, glass, bottle, largeBottle

        public var id: String { rawValue }

        /// Round in both units, to within 5 ml: 8, 12, 17 and 25 fl oz.
        public var ml: Double {
            switch self {
            case .cup: 240
            case .glass: 350
            case .bottle: 500
            case .largeBottle: 740
            }
        }

        public var title: String {
            switch self {
            case .cup: "Cup"
            case .glass: "Glass"
            case .bottle: "Bottle"
            case .largeBottle: "Large bottle"
            }
        }
    }

    public static func totalMl(_ drinks: [Water], on day: StreakTracker.Day) -> Double {
        drinks.filter { $0.day == day }.reduce(0) { $0 + $1.ml }
    }

    /// 1 means the goal is met; it can go past 1.
    public static func goalShare(totalMl: Double, goalMl: Double) -> Double {
        goalMl > 0 ? totalMl / goalMl : 0
    }
}
