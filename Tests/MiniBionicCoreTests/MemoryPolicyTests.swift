import Testing
@testable import MiniBionicCore

@Suite("Memory limit and duplicate copies")
struct MemoryPolicyTests {
    let gb: Int64 = 1_000_000_000

    func model(_ identifier: String, key: String? = nil, gb size: Int64 = 10, busy: Bool = false, used: Int64? = nil) -> LoadedModel {
        LoadedModel(modelKey: key ?? MemoryPolicy.baseIdentifier(identifier), displayName: identifier, identifier: identifier,
                    sizeBytes: size * gb, activity: busy ? .generating : .idle, lastUsedTime: used)
    }

    @Test("reads the model behind a :N copy")
    func baseIdentifier() {
        #expect(MemoryPolicy.baseIdentifier("qwen:3") == "qwen")
        #expect(MemoryPolicy.baseIdentifier("qwen") == "qwen")
        #expect(MemoryPolicy.baseIdentifier("org/model:q4") == "org/model:q4")
    }

    @Test("never loads a model that already has a copy loaded, :N copies included")
    func noDuplicates() {
        let loaded = [model("qwen:2", key: "qwen")]
        #expect(MemoryPolicy.loadDecision(modelKey: "qwen", sizeBytes: 35 * gb, loaded: loaded, bionicBytes: 0, limitBytes: 100 * gb) == .alreadyLoaded)
    }

    @Test("never starts a second load while one is in progress")
    func noLoadWhileLoading() {
        #expect(MemoryPolicy.loadDecision(modelKey: "qwen", sizeBytes: 1, loaded: [], loading: ["qwen"], bionicBytes: 0, limitBytes: 100 * gb) == .alreadyLoaded)
    }

    @Test("refuses a load that would go over the limit")
    func overLimit() {
        let decision = MemoryPolicy.loadDecision(modelKey: "qwen", sizeBytes: 35 * gb, loaded: [], bionicBytes: 70 * gb, limitBytes: 96 * gb)
        #expect(decision == .overLimit(projectedBytes: 105 * gb, limitBytes: 96 * gb))
        #expect(MemoryPolicy.loadDecision(modelKey: "qwen", sizeBytes: 20 * gb, loaded: [], bionicBytes: 70 * gb, limitBytes: 96 * gb) == .allowed)
    }

    @Test("default limit is 75% of memory")
    func defaultLimit() {
        #expect(MemoryPolicy.defaultLimitGB(totalBytes: 128 * 1_073_741_824) == 96)
        #expect(MemoryPolicy.defaultLimitGB(totalBytes: 16 * 1_073_741_824) == 12)
    }

    @Test("finds extra copies and keeps the first")
    func duplicates() {
        let loaded = [model("qwen:3", key: "qwen"), model("qwen", key: "qwen"), model("qwen:2", key: "qwen"), model("inkling")]
        #expect(MemoryPolicy.duplicates(in: loaded).map(\.identifier) == ["qwen:2", "qwen:3"])
    }

    @Test("under the limit, nothing is unloaded")
    func underLimit() {
        #expect(MemoryPolicy.unloadPlan(loaded: [model("a")], bionicBytes: 50 * gb, limitBytes: 96 * gb, pinned: []).isEmpty)
    }

    @Test("over the limit, unloads extra copies first, then idle models oldest first")
    func plan() {
        let loaded = [
            model("qwen", key: "qwen", gb: 35), model("qwen:2", key: "qwen", gb: 35),
            model("old", gb: 10, used: 100), model("new", gb: 10, used: 900),
        ]
        let plan = MemoryPolicy.unloadPlan(loaded: loaded, bionicBytes: 140 * gb, limitBytes: 96 * gb, pinned: ["qwen"])
        #expect(plan.map(\.identifier) == ["qwen:2", "old"])
    }

    @Test("never unloads a pinned model or one that is working")
    func protectsPinnedAndBusy() {
        let loaded = [model("pinned", gb: 50, used: 1), model("busy", gb: 50, busy: true), model("idle", gb: 10, used: 5)]
        let plan = MemoryPolicy.unloadPlan(loaded: loaded, bionicBytes: 200 * gb, limitBytes: 50 * gb, pinned: ["pinned"])
        #expect(plan.map(\.identifier) == ["idle"])
    }

    @Test("a working extra copy is left alone")
    func busyDuplicate() {
        let loaded = [model("qwen", gb: 35), model("qwen:2", key: "qwen", gb: 35, busy: true)]
        #expect(MemoryPolicy.unloadPlan(loaded: loaded, bionicBytes: 100 * gb, limitBytes: 50 * gb, pinned: ["qwen"]).isEmpty)
    }
}
