import MiniBionicCore
import SwiftUI

struct LoadedSection: View {
    let store: Store

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            SectionTitle("Loaded models", count: store.loaded.count)
            if store.loaded.isEmpty {
                Text(store.isHealthy ? "No models loaded" : "—").font(.caption).foregroundStyle(.secondary)
            }
            ForEach(store.loaded) { model in
                LoadedRow(model: model, store: store)
            }
        }
    }
}

struct LoadedRow: View {
    let model: LoadedModel
    let store: Store

    var body: some View {
        HStack(spacing: 8) {
            Group {
                if model.activity.isBusy {
                    WorkingSpinner()
                } else {
                    Image(systemName: "circle").foregroundStyle(.green).font(.system(size: 8))
                        .accessibilityHidden(true)
                }
            }
            .frame(width: 12)
            VStack(alignment: .leading, spacing: 1) {
                Text(model.displayName).font(.callout).lineLimit(1)
                Text(details).font(.caption2)
                    .foregroundStyle(model.activity.isBusy ? Color.accentColor : .secondary)
                    .fontWeight(model.activity.isBusy ? .medium : .regular)
                    .lineLimit(1)
            }
            Spacer()
            if store.busyKeys.contains(model.modelKey) {
                ProgressView().controlSize(.small)
            } else {
                Button("Reload", systemImage: "arrow.clockwise") { Task { await store.reload(model) } }
                    .help("Unload and load again")
                Button("Eject", systemImage: "eject") { Task { await store.eject(model) } }
                    .help("Unload from memory")
            }
        }
        .labelStyle(.iconOnly)
        .buttonStyle(.borderless)
    }

    private var details: String {
        var parts = [model.activity.label]
        if model.queued > 0 { parts.append("\(model.queued) waiting") }
        if let context = model.contextLength { parts.append("\(context / 1024)K ctx") }
        if let size = model.sizeBytes { parts.append(Format.bytes(size)) }
        return parts.joined(separator: " · ")
    }
}

struct DiskSection: View {
    let store: Store

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            SectionTitle("My models", count: store.onDisk.count)
            ForEach(store.onDisk) { model in
                DiskRow(model: model, store: store)
            }
            if !store.onDisk.isEmpty {
                Text("Pin a model to have the pulse check reload it if it drops.")
                    .font(.caption2).foregroundStyle(.tertiary)
            }
        }
    }
}

struct DiskRow: View {
    let model: DiskModel
    let store: Store

    private var isLoaded: Bool { store.loaded.contains { $0.modelKey == model.modelKey } }

    var body: some View {
        HStack(spacing: 8) {
            Button(store.isKept(model.modelKey) ? "Unpin" : "Pin",
                   systemImage: store.isKept(model.modelKey) ? "pin.fill" : "pin") {
                store.toggleKeep(model.modelKey)
            }
            .help(store.isKept(model.modelKey) ? "Pinned: kept loaded by the pulse check" : "Keep this model loaded")
            VStack(alignment: .leading, spacing: 1) {
                Text(model.displayName).font(.callout).lineLimit(1)
                Text(details).font(.caption2).foregroundStyle(.secondary).lineLimit(1)
            }
            Spacer()
            if store.busyKeys.contains(model.modelKey) {
                ProgressView().controlSize(.small)
            } else if isLoaded {
                Text("Loaded").font(.caption2).foregroundStyle(.green)
            } else {
                Button("Load", systemImage: "play.circle") { Task { await store.load(model.modelKey) } }
                    .help("Load with Bionic's saved settings")
                    .disabled(!store.isHealthy)
            }
        }
        .labelStyle(.iconOnly)
        .buttonStyle(.borderless)
    }

    private var details: String {
        [model.paramsString, model.quantizationName, model.sizeBytes.map(Format.bytes)]
            .compactMap { $0 }.joined(separator: " · ")
    }
}

struct SectionTitle: View {
    let title: String
    let count: Int?

    init(_ title: String, count: Int?) {
        self.title = title
        self.count = count
    }

    var body: some View {
        HStack {
            Text(title).font(.subheadline.weight(.semibold))
            if let count { Text("\(count)").font(.caption).foregroundStyle(.secondary) }
        }
    }
}

enum Format {
    static func bytes(_ value: Int64) -> String {
        ByteCountFormatter.string(fromByteCount: value, countStyle: .file)
    }

    static func gigabytes(_ value: UInt64) -> String {
        String(format: "%.0f GB", Double(value) / 1_073_741_824)
    }

    /// Memory in the same GB as the Mac's RAM size and the memory limit (1 GB = 1024³ bytes).
    static func memory(_ value: Int64) -> String {
        String(format: "%.1f GB", Double(value) / 1_073_741_824)
    }

    static func tokens(_ value: Int) -> String {
        value >= 1000 ? String(format: "%.1fK", Double(value) / 1000) : "\(value)"
    }
}
