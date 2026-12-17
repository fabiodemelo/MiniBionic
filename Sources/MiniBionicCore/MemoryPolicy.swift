import Foundation

/// Keeps Bionic under a memory limit and stops a model from being loaded twice.
/// Pure, so it can be tested without Bionic.
public enum MemoryPolicy {
    public enum LoadDecision: Equatable, Sendable {
        case allowed
        /// A copy is already loaded (or loading): loading again would make a duplicate.
        case alreadyLoaded
        /// Bionic's memory plus the model would go over the limit.
        case overLimit(projectedBytes: Int64, limitBytes: Int64)
    }

    /// The default limit: 75% of the computer's memory, in whole GB.
    public static func defaultLimitGB(totalBytes: UInt64) -> Int {
        max(1, Int(Double(totalBytes) * 0.75 / 1_073_741_824))
    }

    /// "model:2" -> "model". Bionic names extra copies of a model with a ":N" suffix.
    public static func baseIdentifier(_ identifier: String) -> String {
        guard let colon = identifier.lastIndex(of: ":") else { return identifier }
        let suffix = identifier[identifier.index(after: colon)...]
        return !suffix.isEmpty && suffix.allSatisfy(\.isNumber) ? String(identifier[..<colon]) : identifier
    }

    public static func isLoaded(_ modelKey: String, in loaded: [LoadedModel]) -> Bool {
        loaded.contains { $0.modelKey == modelKey || baseIdentifier($0.identifier) == modelKey }
    }

    public static func loadDecision(
        modelKey: String, sizeBytes: Int64?, loaded: [LoadedModel], loading: Set<String> = [],
        bionicBytes: Int64, limitBytes: Int64
    ) -> LoadDecision {
        if loading.contains(modelKey) || isLoaded(modelKey, in: loaded) { return .alreadyLoaded }
        let projected = bionicBytes + (sizeBytes ?? 0)
        return projected > limitBytes ? .overLimit(projectedBytes: projected, limitBytes: limitBytes) : .allowed
    }

    /// Extra copies of a model: every instance but the first of each model.
    /// The first is the one named exactly like the model, else the lowest ":N".
    public static func duplicates(in loaded: [LoadedModel]) -> [LoadedModel] {
        Dictionary(grouping: loaded, by: { baseIdentifier($0.identifier) })
            .values
            .flatMap { group in group.sorted { copyNumber($0) < copyNumber($1) }.dropFirst() }
            .sorted { $0.identifier < $1.identifier }
    }

    private static func copyNumber(_ model: LoadedModel) -> Int {
        guard model.identifier != baseIdentifier(model.identifier),
              let suffix = model.identifier.split(separator: ":").last else { return 0 }
        return Int(suffix) ?? 0
    }

    /// What to unload to get Bionic back under the limit: extra copies first, then idle
    /// models, least recently used first. Never a pinned model, never one that's working.
    public static func unloadPlan(
        loaded: [LoadedModel], bionicBytes: Int64, limitBytes: Int64, pinned: Set<String>
    ) -> [LoadedModel] {
        var excess = bionicBytes - limitBytes
        guard excess > 0 else { return [] }
        let extras = duplicates(in: loaded).filter { !$0.activity.isBusy }
        let extraIDs = Set(extras.map(\.identifier))
        let idle = loaded
            .filter { !extraIDs.contains($0.identifier) && !$0.activity.isBusy && !pinned.contains($0.modelKey) }
            .sorted { ($0.lastUsedTime ?? 0, $0.identifier) < ($1.lastUsedTime ?? 0, $1.identifier) }
        var plan: [LoadedModel] = []
        for model in extras + idle where excess > 0 {
            plan.append(model)
            excess -= model.sizeBytes ?? 0
        }
        return plan
    }
}
