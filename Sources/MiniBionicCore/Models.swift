import Foundation

/// What a loaded model is doing right now, from `lms ps --json` "status".
public enum ModelActivity: Equatable, Sendable {
    case idle, generating, processingPrompt, loading
    case other(String)

    init(raw: String?) {
        switch raw?.lowercased() {
        case nil, "idle": self = .idle
        case "generating": self = .generating
        case "processingprompt", "processing_prompt": self = .processingPrompt
        case "loading": self = .loading
        case let value?: self = .other(value)
        }
    }

    public var isBusy: Bool {
        switch self {
        case .generating, .processingPrompt, .loading: true
        default: false
        }
    }

    public var label: String {
        switch self {
        case .idle: "Idle"
        case .generating: "Generating"
        case .processingPrompt: "Reading prompt"
        case .loading: "Loading"
        case .other(let value): value.capitalized
        }
    }
}

/// A model loaded in Bionic (one row of `lms ps --json`).
public struct LoadedModel: Identifiable, Equatable, Sendable {
    public let modelKey: String
    public let displayName: String
    public let identifier: String
    public let sizeBytes: Int64?
    public let contextLength: Int?
    public let activity: ModelActivity
    public let queued: Int
    public let engine: String?
    public let quantizationName: String?
    /// When Bionic last used it, in milliseconds since 1970 (nil if never).
    public let lastUsedTime: Int64?

    public var id: String { identifier }

    public init(
        modelKey: String, displayName: String, identifier: String, sizeBytes: Int64? = nil,
        contextLength: Int? = nil, activity: ModelActivity = .idle, queued: Int = 0,
        engine: String? = nil, quantizationName: String? = nil, lastUsedTime: Int64? = nil
    ) {
        self.modelKey = modelKey
        self.displayName = displayName
        self.identifier = identifier
        self.sizeBytes = sizeBytes
        self.contextLength = contextLength
        self.activity = activity
        self.queued = queued
        self.engine = engine
        self.quantizationName = quantizationName
        self.lastUsedTime = lastUsedTime
    }
}

/// A model on disk (one row of `lms ls --json`).
public struct DiskModel: Identifiable, Equatable, Sendable {
    public let modelKey: String
    public let displayName: String
    public let sizeBytes: Int64?
    public let paramsString: String?
    public let quantizationName: String?

    public var id: String { modelKey }
}
