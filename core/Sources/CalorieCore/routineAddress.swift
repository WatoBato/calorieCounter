import Foundation

extension RoutineClient.Routine {
    /// The routine's id, from the address of its API trigger or from the id alone. Nil for anything else, such as
    /// a token pasted in the wrong place.
    public static func id(in address: String) -> String? {
        if let match = address.firstMatch(of: #/api\.anthropic\.com/v1/claude_code/routines/([A-Za-z0-9_-]+)/fire\b/#) { return String(match.1) }
        return address.trimmingCharacters(in: .whitespacesAndNewlines).wholeMatch(of: #/trig_[A-Za-z0-9_-]+/#).map { String($0.0) }
    }
}
