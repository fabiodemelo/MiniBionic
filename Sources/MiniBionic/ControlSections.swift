import MiniBionicCore
import SwiftUI

struct TokenSection: View {
    let stats: LogStats.Summary

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            SectionTitle("Tokens today", count: stats.replies)
            HStack(spacing: 16) {
                Stat(label: "Written", value: Format.tokens(stats.totalCompletionTokens))
                Stat(label: "Last reply", value: stats.last.map { Format.tokens($0.completionTokens) } ?? "—")
                Stat(label: "Speed", value: stats.last.map { String(format: "%.0f tok/s", $0.tokensPerSecond) } ?? "—")
                Stat(label: "Last prompt", value: stats.last?.promptTokens.map(Format.tokens) ?? "—")
            }
        }
    }
}

struct Stat: View {
    let label: String
    let value: String

    var body: some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(value).font(.callout.monospacedDigit())
            Text(label).font(.caption2).foregroundStyle(.secondary)
        }
        .accessibilityElement(children: .combine)
    }
}

struct MemorySection: View {
    @Bindable var store: Store
    @State private var memory = MemoryProbe.snapshot()
    private static let refreshEvery: Duration = .seconds(3)

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            SectionTitle("Memory", count: nil)
            HStack(spacing: 16) {
                Stat(label: "Bionic + models", value: Format.memory(Int64(memory.bionicBytes)))
                Stat(label: "Mac in use", value: "\(Format.gigabytes(memory.macUsedBytes)) / \(Format.gigabytes(memory.macTotalBytes))")
                Stat(label: "Mini Bionic", value: Format.bytes(Int64(memory.ownBytes)))
            }
            ProgressView(value: memory.macUsedFraction)
                .tint(memory.macUsedFraction > 0.85 ? .orange : .accentColor)
                .accessibilityLabel("Mac memory in use")
            Stepper(value: $store.memoryLimitGB, in: Store.limitRange) {
                Text("Keep Bionic under \(store.memoryLimitGB) GB").font(.caption)
            }
            Text("Loads that would go over are refused. If Bionic goes over, extra copies and idle models are unloaded, never pinned or working ones.")
                .font(.caption2).foregroundStyle(.secondary)
        }
        // Updates only while the panel is open.
        .task {
            while !Task.isCancelled {
                memory = await Task.detached { MemoryProbe.snapshot() }.value
                try? await Task.sleep(for: Self.refreshEvery)
            }
        }
    }
}

struct PulseSection: View {
    @Bindable var store: Store

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Toggle("Pulse check", isOn: $store.pulseEnabled)
                .font(.subheadline.weight(.semibold))
            Stepper(value: $store.pulseMinutes, in: Store.minutesRange) {
                Text("Every \(store.pulseMinutes) min")
            }
            .disabled(!store.pulseEnabled)
            Text(summary).font(.caption2).foregroundStyle(.secondary)
            Toggle("Open Mini Bionic at login", isOn: Binding(
                get: { store.launchAtLogin }, set: { store.launchAtLogin = $0 }))
                .font(.caption)
        }
    }

    private var summary: String {
        var parts = ["Restarts Bionic if it's closed or stops answering, and reloads pinned models."]
        if let last = store.lastPulse { parts.append("Last check \(last.formatted(date: .omitted, time: .shortened)).") }
        if store.restartCount > 0, let restart = store.lastRestart {
            parts.append("Restarted \(store.restartCount)×, last at \(restart.formatted(date: .omitted, time: .shortened)).")
        }
        return parts.joined(separator: " ")
    }
}

struct ActionsRow: View {
    let store: Store
    let updater: Updater
    @State private var confirmRestart = false

    var body: some View {
        HStack {
            Button("Check now") {
                Task {
                    await store.pulse()
                    await updater.check()
                }
            }
            .help("Checks Bionic now, and looks for a newer Mini Bionic")
            Button(confirmRestart ? "Confirm restart" : "Restart Bionic") { restartTapped() }
                .tint(confirmRestart ? .red : nil)
                .disabled(store.restarting)
            Spacer()
            Button("Open Bionic") { store.openBionic() }
            Button("Quit", systemImage: "power") { NSApplication.shared.terminate(nil) }
                .labelStyle(.iconOnly)
                .help("Quit Mini Bionic (Bionic keeps running)")
        }
        .controlSize(.small)
    }

    /// A restart stops any reply in progress, so a busy Bionic needs a second click.
    private func restartTapped() {
        if store.isBusy && !confirmRestart {
            confirmRestart = true
            Task {
                try? await Task.sleep(for: .seconds(5))
                confirmRestart = false
            }
            return
        }
        confirmRestart = false
        Task { await store.restartBionic(reason: "you asked") }
    }
}
