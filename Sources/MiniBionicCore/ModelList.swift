import Foundation

/// Decodes the JSON that `lms ps --json` and `lms ls --json` print.
public enum ModelList {
    public enum DecodeError: Error, Equatable {
        case noJSON
    }

    private struct Quantization: Decodable { let name: String? }

    private struct Row: Decodable {
        let type: String?
        let modelKey: String
        let displayName: String?
        let identifier: String?
        let sizeBytes: Int64?
        let contextLength: Int?
        let status: String?
        let queued: Int?
        let engine: String?
        let paramsString: String?
        let quantization: Quantization?
        let lastUsedTime: Int64?
    }

    public static func decodeLoaded(_ text: String) throws -> [LoadedModel] {
        try rows(text).map { row in
            LoadedModel(
                modelKey: row.modelKey,
                displayName: row.displayName ?? row.modelKey,
                identifier: row.identifier ?? row.modelKey,
                sizeBytes: row.sizeBytes,
                contextLength: row.contextLength,
                activity: ModelActivity(raw: row.status),
                queued: row.queued ?? 0,
                engine: row.engine,
                quantizationName: row.quantization?.name,
                lastUsedTime: row.lastUsedTime
            )
        }
    }

    /// Chat models only: embedding models can't be talked to, so they're left out.
    public static func decodeDisk(_ text: String) throws -> [DiskModel] {
        try rows(text)
            .filter { $0.type != "embedding" }
            .map { row in
                DiskModel(
                    modelKey: row.modelKey,
                    displayName: row.displayName ?? row.modelKey,
                    sizeBytes: row.sizeBytes,
                    paramsString: row.paramsString,
                    quantizationName: row.quantization?.name
                )
            }
    }

    /// `lms` can print status lines before the JSON; start at the first "[".
    private static func rows(_ text: String) throws -> [Row] {
        guard let start = text.firstIndex(of: "[") else { throw DecodeError.noJSON }
        return try JSONDecoder().decode([Row].self, from: Data(text[start...].utf8))
    }
}
