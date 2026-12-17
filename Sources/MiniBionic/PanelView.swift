import MiniBionicCore
import SwiftUI

struct PanelView: View {
    @Bindable var store: Store
    let updater: Updater

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            StatusHeader(store: store)
            if let message = store.message {
                MessageBanner(text: message, dismiss: store.dismissMessage)
            }
            SectionCard { LoadedSection(store: store) }
            SectionCard { DiskSection(store: store) }
            SectionCard { TokenSection(stats: store.stats) }
            SectionCard { MemorySection(store: store) }
            SectionCard { PulseSection(store: store) }
            ActionsRow(store: store, updater: updater)
            UpdateBar(updater: updater)
            FooterView()
        }
        .padding(14)
        .frame(width: 360)
        .background(Color.white)
        .task { await store.refresh() }
    }
}

/// The light tinted box each group sits on.
struct SectionCard<Content: View>: View {
    @ViewBuilder let content: Content

    var body: some View {
        content
            .padding(.horizontal, 12)
            .padding(.vertical, 10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color.accentColor.opacity(0.08), in: RoundedRectangle(cornerRadius: 10))
    }
}

/// A turning arc, shown wherever a model is working.
struct WorkingSpinner: View {
    var size: CGFloat = 12
    @State private var turning = false

    var body: some View {
        ZStack {
            Circle().stroke(Color.accentColor.opacity(0.2), lineWidth: size / 6)
            Circle()
                .trim(from: 0, to: 0.28)
                .stroke(Color.accentColor, style: StrokeStyle(lineWidth: size / 6, lineCap: .round))
                .rotationEffect(.degrees(turning ? 360 : 0))
        }
        .frame(width: size, height: size)
        .onAppear {
            withAnimation(.linear(duration: 1).repeatForever(autoreverses: false)) { turning = true }
        }
        .accessibilityLabel("Working")
    }
}

struct StatusHeader: View {
    let store: Store

    var body: some View {
        HStack(spacing: 10) {
            Circle()
                .fill(color)
                .frame(width: 10, height: 10)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 1) {
                Text("Mini Bionic").font(.headline)
                Text(statusText).font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
            if store.isHealthy && store.isBusy { WorkingSpinner(size: 16) }
        }
        .accessibilityElement(children: .combine)
    }

    private var color: Color {
        switch store.health {
        case .running: .green
        case .appNotRunning: .red
        case .serverUnresponsive: .orange
        }
    }

    private var statusText: String {
        if store.restarting { return "Restarting Bionic…" }
        switch store.health {
        case .running:
            let working = store.loaded.filter { $0.activity.isBusy }.count
            return working > 0 ? "Bionic is working · \(working) model\(working == 1 ? "" : "s") busy" : "Bionic is running"
        case .appNotRunning: return "Bionic isn't running"
        case .serverUnresponsive: return "Bionic isn't answering"
        }
    }
}

struct MessageBanner: View {
    let text: String
    let dismiss: () -> Void

    var body: some View {
        HStack(alignment: .top) {
            Text(text).font(.caption).fixedSize(horizontal: false, vertical: true)
            Spacer()
            Button("Dismiss", systemImage: "xmark", action: dismiss)
                .labelStyle(.iconOnly)
                .buttonStyle(.borderless)
        }
        .padding(8)
        .background(.quaternary, in: RoundedRectangle(cornerRadius: 6))
    }
}

struct UpdateBar: View {
    let updater: Updater

    var body: some View {
        switch updater.phase {
        case .idle:
            EmptyView()
        case .available(let version):
            bar {
                VStack(alignment: .leading, spacing: 1) {
                    Text("Update available: \(version)").font(.caption.weight(.semibold))
                    Text("You have \(Updater.currentVersion.description)").font(.caption2).foregroundStyle(.secondary)
                }
                Spacer()
                Button("Update now") { Task { await updater.installNow() } }
                    .buttonStyle(.borderedProminent)
                    .tint(.green)
                    .controlSize(.small)
            }
        case .working(let stage):
            bar {
                ProgressView().controlSize(.small)
                Text("\(stage.label)…").font(.caption)
                Spacer()
            }
        case .failed(let reason):
            bar {
                Text(reason).font(.caption).fixedSize(horizontal: false, vertical: true)
                Spacer()
                Button("OK") { updater.dismissFailure() }.controlSize(.small)
            }
        }
    }

    private func bar<Content: View>(@ViewBuilder _ content: () -> Content) -> some View {
        HStack(spacing: 8) { content() }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .background(Color.green.opacity(0.14), in: RoundedRectangle(cornerRadius: 10))
    }
}

struct FooterView: View {
    private static let releasesURL = URL(string: "https://github.com/\(Release.repository)/releases")!

    var body: some View {
        VStack(spacing: 2) {
            Link(destination: URL(string: "https://www.demelos.com")!) {
                Text("Powered by ") + Text("demelos LLC").bold()
            }
            .font(.caption2)
            Link("Version \(Updater.currentVersion.description)", destination: Self.releasesURL)
                .font(.caption2.monospacedDigit())
                .help("See all releases")
        }
        .foregroundStyle(.secondary)
        .frame(maxWidth: .infinity)
    }
}
