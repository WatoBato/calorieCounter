import Foundation

/// One question to a vision model that must answer with JSON matching `schemaJson`.
public struct ModelRequest: Sendable {
    public enum Effort: String, Sendable, Codable, CaseIterable { case low, medium, high }

    public var system: String
    public var userText: String
    public var photos: [MealPhoto]
    /// JSON Schema as text. Every object lists all its keys as required and sets additionalProperties to false.
    public var schemaJson: String
    /// Lets the model search and read the web before it answers.
    public var allowsWeb: Bool
    public var effort: Effort

    public init(system: String, userText: String, photos: [MealPhoto] = [], schemaJson: String, allowsWeb: Bool = false, effort: Effort = .medium) {
        self.system = system
        self.userText = userText
        self.photos = photos
        self.schemaJson = schemaJson
        self.allowsWeb = allowsWeb
        self.effort = effort
    }
}

public struct ModelReply: Sendable {
    /// The JSON answer, matching the request's schema.
    public var json: Data
    public var inputTokens: Int
    public var outputTokens: Int
    public var webSearches: Int

    public init(json: Data, inputTokens: Int = 0, outputTokens: Int = 0, webSearches: Int = 0) {
        self.json = json
        self.inputTokens = inputTokens
        self.outputTokens = outputTokens
        self.webSearches = webSearches
    }
}

/// Claude's monthly spend cap comes as `server(status: 429, ...)`; its message says when access resumes.
public enum ModelError: Error, Equatable, Sendable {
    case missingKey, badKey, rateLimited(retryAfter: Double?), overloaded, refused, badAnswer(String), network(String), server(status: Int, message: String)
}

/// Any AI that can look at photos and answer in JSON. `AnthropicClient` is the one the app ships with.
public protocol ModelClient: Sendable {
    func answer(_ request: ModelRequest) async throws -> ModelReply
}
