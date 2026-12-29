@preconcurrency import AVFoundation
import Observation
import Speech

/// Writes down what the user says. The sound stays on the phone.
@Observable
final class Dictation {
    enum Phase { case off, starting, listening, ending }

    private(set) var phase = Phase.off
    var problem: String?
    @ObservationIgnored private var microphone: Microphone?
    @ObservationIgnored private var work: Task<Void, Never>?

    /// Passes `text` on with the words that the user adds, again and again until `stop`.
    func start(after text: String, write: @escaping (String) -> Void) {
        guard work == nil else { return }
        phase = .starting
        work = Task {
            do { try await listen(after: text, write) } catch {
                if !Task.isCancelled, phase != .ending { problem = (error as? Problem ?? .failed).message }
            }
            if !Task.isCancelled { (phase, work) = (.off, nil) }
        }
    }

    /// Returns once the last words are written.
    func stop() async {
        if let microphone {
            phase = .ending
            microphone.stop()
            await work?.value
        } else {
            work?.cancel()
            (phase, work) = (.off, nil)
        }
    }

    private func listen(after text: String, _ write: (String) -> Void) async throws {
        guard await AVAudioApplication.requestRecordPermission() else { throw Problem.refused }
        let transcriber = DictationTranscriber(locale: try await Self.locale(), preset: .progressiveShortDictation)
        if let missing = try await AssetInventory.assetInstallationRequest(supporting: [transcriber]) { try await missing.downloadAndInstall() }
        guard let format = await SpeechAnalyzer.bestAvailableAudioFormat(compatibleWith: [transcriber]) else { throw Problem.failed }
        try Task.checkCancellation()
        let microphone = try Microphone(format: format)
        (self.microphone, phase) = (microphone, .listening)
        defer {
            microphone.stop()
            self.microphone = nil
        }
        let analyzer = SpeechAnalyzer(modules: [transcriber])
        try await analyzer.start(inputSequence: microphone.sound)
        async let end: Void = analyzer.finalizeAndFinishThroughEndOfInput()
        var settled = text
        for try await result in transcriber.results {
            let words = String(result.text.characters)
            let needsSpace = settled.last?.isWhitespace == false && words.first?.isWhitespace == false
            let written = settled + (needsSpace ? " " : "") + words
            write(written)
            if result.isFinal { settled = written }
        }
        try await end
    }

    /// The first of the user's languages that the phone can write down.
    private static func locale() async throws -> Locale {
        for language in Locale.preferredLanguages {
            if let locale = await DictationTranscriber.supportedLocale(equivalentTo: Locale(identifier: language)) { return locale }
        }
        throw Problem.language
    }

    fileprivate nonisolated enum Problem: Error {
        case refused, language, failed

        var message: String {
            switch self {
            case .refused: String(localized: "Turn on the microphone for Tare in the Settings app, then try again.")
            case .language: String(localized: "This phone can't write down your language. Type it instead.")
            case .failed: String(localized: "Listening did not work. Check your connection and try again, or type it.")
            }
        }
    }
}

/// What the microphone hears, in the format the analyzer takes.
private nonisolated final class Microphone {
    let sound: AsyncStream<AnalyzerInput>
    private let line: AsyncStream<AnalyzerInput>.Continuation
    private let engine = AVAudioEngine()
    private var observers: [any NSObjectProtocol] = []

    init(format: AVAudioFormat) throws {
        (sound, line) = AsyncStream<AnalyzerInput>.makeStream()
        do { try start(format) } catch {
            stop()
            throw error
        }
        // A call, Siri or new headphones stop the engine. The words so far stay.
        observers = [AVAudioSession.interruptionNotification, Notification.Name.AVAudioEngineConfigurationChange].map {
            NotificationCenter.default.addObserver(forName: $0, object: nil, queue: nil) { [line] _ in line.finish() }
        }
    }

    private func start(_ format: AVAudioFormat) throws {
        try AVAudioSession.sharedInstance().setCategory(.record, mode: .measurement)
        try AVAudioSession.sharedInstance().setActive(true)
        let heard = engine.inputNode.outputFormat(forBus: 0)
        guard heard.sampleRate > 0, let converter = AVAudioConverter(from: heard, to: format) else { throw Dictation.Problem.failed }
        converter.primeMethod = .none
        engine.inputNode.installTap(onBus: 0, bufferSize: 4096, format: heard) { [line] buffer, _ in
            if let converted = Self.convert(buffer, with: converter) { line.yield(AnalyzerInput(buffer: converted)) }
        }
        engine.prepare()
        try engine.start()
    }

    func stop() {
        observers.forEach { NotificationCenter.default.removeObserver($0) }
        engine.inputNode.removeTap(onBus: 0)
        engine.stop()
        line.finish()
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
    }

    private static func convert(_ buffer: AVAudioPCMBuffer, with converter: AVAudioConverter) -> AVAudioPCMBuffer? {
        let ratio = converter.outputFormat.sampleRate / converter.inputFormat.sampleRate
        let length = AVAudioFrameCount((Double(buffer.frameLength) * ratio).rounded(.up))
        guard let converted = AVAudioPCMBuffer(pcmFormat: converter.outputFormat, frameCapacity: length) else { return nil }
        // The converter asks again for more, but there is only this one.
        nonisolated(unsafe) var isRead = false
        let status = converter.convert(to: converted, error: nil) { _, input in
            defer { isRead = true }
            input.pointee = isRead ? .noDataNow : .haveData
            return isRead ? nil : buffer
        }
        return status == .error || converted.frameLength == 0 ? nil : converted
    }
}
