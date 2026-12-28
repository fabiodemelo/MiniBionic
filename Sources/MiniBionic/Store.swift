import Foundation
import MiniBionicCore
import Observation
import ServiceManagement

/// Everything the panel shows, plus the pulse check that keeps Bionic up.
@MainActor
@Observable
final class Store {
    private(set) var health: BionicHealth = .running
    private(set) var loaded: [LoadedModel] = []
    private(set) var onDisk: [DiskModel] = []
    private(set) var stats = LogStats.Summary([])
    private(set) var lastPulse: Date?
    private(set) var lastRestart: Date?
    private(set) var restartCount = 0
    private var refreshCount = 0
    private(set) var busyKeys: Set<String> = []
    private(set) var message: String?
    private(set) var restarting = false
    /// True once the first refresh has finished.
    private(set) var hasRefreshed = false

    var pulseEnabled: Bool { didSet { save(); schedulePulse() } }
    var pulseMinutes: Int { didSet { save(); schedulePulse() } }
    private(set) var keepLoaded: Set<String> { didSet { save() } }
    /// Keep Bionic under this many GB: loads that would go over are refused, and idle
    /// models are unloaded when it's over.
    var memoryLimitGB: Int { didSet { save(); Task { await enforceMemoryLimit() } } }
    private(set) var bionicBytes: Int64 = 0
    private var enforcing = false

    private let client = BionicClient()
    let loginItem = LoginItem(service: SystemLoginItem())
    private let policy = PulsePolicy()
    private var pulseState = PulseState()
    private var pulseTask: Task<Void, Never>?
    private var refreshTask: Task<Void, Never>?
    private let defaults = UserDefaults.standard

    static let refreshSeconds: UInt64 = 15
    static let diskRefreshEvery = 8
    static let minutesRange = 1...120
    static let totalGB = Int(ProcessInfo.processInfo.physicalMemory / 1_073_741_824)
    static let limitRange = 2...max(2, totalGB)
    private static let bytesPerGB: Int64 = 1_073_741_824

    init() {
        pulseEnabled = defaults.object(forKey: "pulseEnabled") as? Bool ?? true
        pulseMinutes = defaults.object(forKey: "pulseMinutes") as? Int ?? 5
        keepLoaded = Set(defaults.stringArray(forKey: "keepLoaded") ?? [])
        let defaultLimit = MemoryPolicy.defaultLimitGB(totalBytes: ProcessInfo.processInfo.physicalMemory)
        memoryLimitGB = min(Self.limitRange.upperBound, max(Self.limitRange.lowerBound,
            defaults.object(forKey: "memoryLimitGB") as? Int ?? defaultLimit))
        schedulePulse()
        refreshTask = Task { [weak self] in
            while !Task.isCancelled {
                await self?.refresh()
                try? await Task.sleep(nanoseconds: Self.refreshSeconds * 1_000_000_000)
            }
        }
    }

    var isHealthy: Bool { health == .running }
    var isBusy: Bool { loaded.contains { $0.activity.isBusy } }

    var launchAtLogin: Bool {
        get { loginItem.isEnabled }
        set {
            do {
                try loginItem.set(newValue)
            } catch {
                message = "Couldn't change Open at Login: \(error.localizedDescription)"
            }
        }
    }

    func isKept(_ key: String) -> Bool { keepLoaded.contains(key) }

    func toggleKeep(_ key: String) {
        if keepLoaded.contains(key) { keepLoaded.remove(key) } else { keepLoaded.insert(key) }
    }

    // MARK: - Refresh

    func refresh() async {
        health = await client.health(appRunning: BionicApp.isRunning)
        if health == .running {
            loaded = (try? await client.loaded()) ?? []
            // The model list on disk rarely changes: re-read it every few refreshes.
            if onDisk.isEmpty || refreshCount % Self.diskRefreshEvery == 0 {
                onDisk = (try? await client.onDisk()) ?? onDisk
            }
            refreshCount += 1
        } else {
            loaded = []
        }
        let client = self.client
        stats = await Task.detached { client.todaysStats() }.value
        bionicBytes = await Self.measureBionic()
        hasRefreshed = true
        await enforceMemoryLimit()
    }

    var limitBytes: Int64 { Int64(memoryLimitGB) * Self.bytesPerGB }

    private static func measureBionic() async -> Int64 {
        await Task.detached { Int64(MemoryProbe.snapshot().bionicBytes) }.value
    }

    /// Over the limit: unload extra ":N" copies, then idle unpinned models, oldest first.
    private func enforceMemoryLimit() async {
        guard !enforcing, health == .running else { return }
        let plan = MemoryPolicy.unloadPlan(loaded: loaded, bionicBytes: bionicBytes, limitBytes: limitBytes, pinned: keepLoaded)
        guard !plan.isEmpty else { return }
        enforcing = true
        defer { enforcing = false }
        ActivityLog.write("memory: Bionic uses \(Format.memory(bionicBytes)), over the \(memoryLimitGB) GB limit")
        for model in plan {
            do {
                try await client.unload(identifier: model.identifier)
                ActivityLog.write("memory: unloaded \(model.identifier) (\(Format.memory(model.sizeBytes ?? 0)))")
            } catch {
                ActivityLog.write("memory: couldn't unload \(model.identifier): \(error)")
            }
        }
        message = "Bionic went over \(memoryLimitGB) GB: unloaded \(plan.map(\.displayName).joined(separator: ", "))."
        loaded = (try? await client.loaded()) ?? loaded
        bionicBytes = await Self.measureBionic()
    }

    // MARK: - Pulse

    private func schedulePulse() {
        pulseTask?.cancel()
        guard pulseEnabled else { return }
        let seconds = UInt64(max(1, pulseMinutes)) * 60
        pulseTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: seconds * 1_000_000_000)
                guard !Task.isCancelled else { return }
                await self?.pulse()
            }
        }
    }

    func pulse() async {
        let health = await client.health(appRunning: BionicApp.isRunning)
        let current = health == .running ? ((try? await client.loaded()) ?? []) : []
        let decision = policy.decide(health: health, loaded: current, keepLoaded: keepLoaded, state: pulseState, now: Date())
        pulseState = decision.state
        lastPulse = Date()
        ActivityLog.write("pulse: \(health) -> \(decision.actions)")
        for action in decision.actions {
            switch action {
            case .restartBionic:
                await restartBionic(reason: health == .appNotRunning ? "Bionic wasn't running" : "Bionic stopped answering")
            case .loadModel(let key):
                await load(key)
            }
        }
        await refresh()
    }

    // MARK: - Actions

    func restartBionic(reason: String) async {
        restarting = true
        defer { restarting = false }
        do {
            if BionicApp.isRunning { try await BionicApp.restart() } else { try await BionicApp.launch() }
            lastRestart = Date()
            restartCount += 1
            message = "Restarted Bionic: \(reason)."
            ActivityLog.write("restart: \(reason)")
        } catch {
            message = "Restart failed: \(error.localizedDescription)"
            ActivityLog.write("restart failed: \(error)")
        }
        try? await Task.sleep(for: .seconds(5))
        await refresh()
    }

    func load(_ key: String) async {
        loaded = (try? await client.loaded()) ?? loaded
        bionicBytes = await Self.measureBionic()
        let size = onDisk.first { $0.modelKey == key }?.sizeBytes
        switch MemoryPolicy.loadDecision(modelKey: key, sizeBytes: size, loaded: loaded, loading: busyKeys,
                                         bionicBytes: bionicBytes, limitBytes: limitBytes) {
        case .alreadyLoaded:
            ActivityLog.write("load skipped \(key): a copy is already loaded or loading")
            return
        case .overLimit(let projected, _):
            message = "Didn't load \(key): Bionic would use \(Format.memory(projected)), over your \(memoryLimitGB) GB limit. Eject a model or raise the limit."
            ActivityLog.write("load refused \(key): \(Format.memory(projected)) would pass the \(memoryLimitGB) GB limit")
            return
        case .allowed:
            break
        }
        busyKeys.insert(key)
        defer { busyKeys.remove(key) }
        do {
            try await client.load(modelKey: key)
            ActivityLog.write("loaded \(key)")
        } catch {
            message = "Couldn't load \(key): \(error.localizedDescription)"
            ActivityLog.write("load failed \(key): \(error)")
        }
        await refresh()
    }

    func eject(_ model: LoadedModel) async {
        busyKeys.insert(model.modelKey)
        defer { busyKeys.remove(model.modelKey) }
        do { try await client.unload(identifier: model.identifier) } catch {
            message = "Couldn't eject \(model.displayName): \(error.localizedDescription)"
        }
        await refresh()
    }

    /// Unload then load again, with Bionic's saved defaults.
    func reload(_ model: LoadedModel) async {
        await eject(model)
        // Reloading the same model frees what it takes back, so the limit check is fair.
        await load(model.modelKey)
    }

    func openBionic() {
        Task { try? await BionicApp.launch(activate: true) }
    }

    func dismissMessage() { message = nil }

    private func save() {
        defaults.set(pulseEnabled, forKey: "pulseEnabled")
        defaults.set(pulseMinutes, forKey: "pulseMinutes")
        defaults.set(keepLoaded.sorted(), forKey: "keepLoaded")
        defaults.set(memoryLimitGB, forKey: "memoryLimitGB")
    }
}

/// The real login item, kept by macOS.
struct SystemLoginItem: LoginItemService {
    var isEnabled: Bool { SMAppService.mainApp.status == .enabled }
    func register() throws { try SMAppService.mainApp.register() }
    func unregister() throws { try SMAppService.mainApp.unregister() }
}

/// Appends to ~/Library/Logs/MiniBionic.log so restarts can be checked later.
enum ActivityLog {
    static let url = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent("Library/Logs/MiniBionic.log")

    static func write(_ line: String) {
        let text = "\(ISO8601DateFormatter().string(from: Date())) \(line)\n"
        guard let data = text.data(using: .utf8) else { return }
        if let handle = try? FileHandle(forWritingTo: url) {
            handle.seekToEndOfFile()
            handle.write(data)
            try? handle.close()
        } else {
            try? data.write(to: url)
        }
    }
}
