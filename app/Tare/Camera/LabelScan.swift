import CalorieCore
import ImageIO
import Vision

extension LabelText {
    /// Reads the panel on the phone itself. Nil when the photo shows none.
    @concurrent static func reading(in photo: Data) async -> LabelReading? {
        var request = RecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.recognitionLanguages = ["en-US", "de-DE", "fr-FR", "es-ES", "it-IT"].map { Locale.Language(identifier: $0) }
        // It would turn figures into words.
        request.usesLanguageCorrection = false
        // Left alone, it skips text smaller than a thirtieth of the photo.
        request.minimumTextHeightFraction = 0.004
        // A label often runs up the side of the pack.
        for side in [CGImagePropertyOrientation.up, .right, .left, .down] {
            guard let found = try? await request.perform(on: photo, orientation: side) else { return nil }
            if let panel = Self.reading(found.compactMap { line($0) }) { return panel }
        }
        return nil
    }

    nonisolated private static func line(_ found: RecognizedTextObservation) -> Line? {
        let start = found.topLeft, end = found.topRight
        guard let text = found.topCandidates(1).first, end.x > start.x else { return nil }
        // Vision counts from the bottom of the photo.
        return Line(
            text.string, x: start.x, y: 1 - start.y, width: end.x - start.x, height: start.y - found.bottomLeft.y,
            slope: (start.y - end.y) / (end.x - start.x), confidence: Double(text.confidence))
    }
}
