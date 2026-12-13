import AppKit
import MiniBionicCore
import SwiftUI

/// The window shown on first launch, after an update, and while an update installs:
/// the animated logo plus a live checklist, so the app never opens an empty window.
@MainActor
final class InstallerWindow {
    enum Mode { case welcome, updating }

    private var window: NSWindow?
    private static let lastSeenKey = "lastSeenVersion"
    private static let size = NSSize(width: 400, height: 470)

    /// True on first launch and on the first launch after an update.
    static var isNewVersion: Bool {
        UserDefaults.standard.string(forKey: lastSeenKey) != Updater.currentVersion.description
    }

    static func markSeen() {
        UserDefaults.standard.set(Updater.currentVersion.description, forKey: lastSeenKey)
    }

    func show(_ mode: Mode, store: Store, updater: Updater, openPanel: @escaping () -> Void) {
        close()
        let view = InstallerView(mode: mode, store: store, updater: updater,
                                 isUpdate: UserDefaults.standard.string(forKey: Self.lastSeenKey) != nil,
                                 done: { [weak self] in self?.close() },
                                 openPanel: { [weak self] in self?.close(); openPanel() })
        let window = NSWindow(contentRect: NSRect(origin: .zero, size: Self.size),
                              styleMask: [.titled, .closable, .fullSizeContentView],
                              backing: .buffered, defer: false)
        window.titlebarAppearsTransparent = true
        window.titleVisibility = .hidden
        window.isMovableByWindowBackground = true
        window.isReleasedWhenClosed = false
        window.backgroundColor = .white
        window.appearance = NSAppearance(named: .aqua)
        window.contentView = NSHostingView(rootView: view)
        window.center()
        window.level = .floating
        self.window = window
        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
        if mode == .welcome { Self.markSeen() }
    }

    func close() {
        window?.close()
        window = nil
    }
}

// MARK: - Content

struct ChecklistItem: Identifiable {
    enum State { case waiting, working, done, failed }
    let id: Int
    let title: String
    let state: State
}

struct InstallerView: View {
    let mode: InstallerWindow.Mode
    let store: Store
    let updater: Updater
    let isUpdate: Bool
    let done: () -> Void
    let openPanel: () -> Void
    /// Snapshot mode: show every step as finished.
    var revealAll = false

    /// Each welcome step is shown ticking for at least this long, so the list reads as progress.
    private static let stepPause: Duration = .milliseconds(550)
    @State private var revealed = 0

    var body: some View {
        VStack(spacing: 18) {
            AnimatedLogo(working: !isFinished)
                .frame(width: 96, height: 96)
                .padding(.top, 30)
            VStack(spacing: 4) {
                Text(title).font(.title2.weight(.semibold))
                Text(subtitle).font(.callout).foregroundStyle(.secondary)
            }
            VStack(alignment: .leading, spacing: 10) {
                ForEach(items) { ChecklistRow(item: $0) }
            }
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color.accentColor.opacity(0.08), in: RoundedRectangle(cornerRadius: 12))
            .animation(.easeOut(duration: 0.25), value: revealed)
            Spacer(minLength: 0)
            footer
        }
        .padding(.horizontal, 28)
        .padding(.bottom, 22)
        .frame(width: 400, height: 470)
        .background(Color.white)
        .task { await revealWelcomeSteps() }
    }

    // MARK: Text

    private var title: String {
        switch mode {
        case .welcome: isUpdate ? "Mini Bionic is up to date" : "Welcome to Mini Bionic"
        case .updating: "Updating Mini Bionic"
        }
    }

    private var subtitle: String {
        switch mode {
        case .welcome: "Version \(Updater.currentVersion.description)"
        case .updating: "\(Updater.currentVersion.description) → \(updater.targetVersion ?? "new version")"
        }
    }

    // MARK: Steps

    private var items: [ChecklistItem] {
        mode == .welcome ? welcomeItems : updateItems
    }

    private var welcomeItems: [ChecklistItem] {
        let found: Bool = store.hasRefreshed
        let bionicText = !found ? "Finding Bionic"
            : store.isHealthy ? "Bionic is running" : "Bionic isn't running yet: the pulse check will start it"
        let modelsText = store.onDisk.isEmpty ? "Reading your models"
            : "Found \(store.onDisk.count) model\(store.onDisk.count == 1 ? "" : "s") on this Mac"
        let pulseText = store.pulseEnabled ? "Pulse check on, every \(store.pulseMinutes) min" : "Pulse check off"
        let steps: [(String, Bool)] = [
            (isUpdate ? "Installed version \(Updater.currentVersion.description)" : "Installed", true),
            (bionicText, found),
            (modelsText, found),
            (pulseText, true),
        ]
        return steps.enumerated().map { index, step in
            let shown = revealAll ? steps.count : revealed
            let state: ChecklistItem.State = index < shown ? (step.1 ? .done : .working)
                : index == shown ? .working : .waiting
            return ChecklistItem(id: index, title: step.0, state: state)
        }
    }

    private var updateItems: [ChecklistItem] {
        Updater.Stage.allCases.map { stage in
            let state: ChecklistItem.State
            switch updater.phase {
            case .working(let current):
                state = stage.rawValue < current.rawValue ? .done : stage == current ? .working : .waiting
            case .failed:
                state = .failed
            case .idle, .available:
                state = .waiting
            }
            return ChecklistItem(id: stage.rawValue, title: stage.label, state: state)
        }
    }

    private var isFinished: Bool {
        mode == .welcome && (revealAll || revealed >= welcomeItems.count) && store.hasRefreshed
    }

    private func revealWelcomeSteps() async {
        guard mode == .welcome, !revealAll else { return }
        while revealed < 4 {
            try? await Task.sleep(for: Self.stepPause)
            // Wait on the Bionic and model steps until the first refresh has answered.
            if (1...2).contains(revealed) && !store.hasRefreshed { continue }
            revealed += 1
        }
    }

    // MARK: Footer

    @ViewBuilder private var footer: some View {
        switch mode {
        case .welcome:
            VStack(spacing: 12) {
                HStack(spacing: 6) {
                    Image(systemName: "arrow.up.right").accessibilityHidden(true)
                    Text("Mini Bionic lives in your menu bar")
                }
                .font(.callout)
                .foregroundStyle(.secondary)
                .opacity(isFinished ? 1 : 0)
                HStack {
                    Button("Close", action: done).keyboardShortcut(.cancelAction)
                    Spacer()
                    Button("Open the panel", action: openPanel)
                        .buttonStyle(.borderedProminent)
                        .keyboardShortcut(.defaultAction)
                        .disabled(!isFinished)
                }
                .controlSize(.large)
            }
        case .updating:
            if case .failed(let reason) = updater.phase {
                VStack(spacing: 12) {
                    Text(reason).font(.callout).foregroundStyle(.red).multilineTextAlignment(.center)
                    Button("Close") { updater.dismissFailure(); done() }.controlSize(.large)
                }
            } else {
                Text("Mini Bionic reopens by itself when it's done.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
        }
    }
}

private struct ChecklistRow: View {
    let item: ChecklistItem

    var body: some View {
        HStack(spacing: 10) {
            ZStack {
                switch item.state {
                case .done:
                    Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
                        .transition(.scale.combined(with: .opacity))
                case .working:
                    WorkingSpinner(size: 15)
                case .waiting:
                    Circle().stroke(Color.secondary.opacity(0.35), lineWidth: 1.5).frame(width: 15, height: 15)
                case .failed:
                    Image(systemName: "xmark.circle.fill").foregroundStyle(.red)
                }
            }
            .font(.system(size: 17))
            .frame(width: 20)
            .accessibilityHidden(true)
            Text(item.title)
                .font(.body)
                .foregroundStyle(item.state == .waiting ? .secondary : .primary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .accessibilityElement(children: .combine)
        .accessibilityValue(item.state == .done ? "done" : item.state == .working ? "in progress" : "")
    }
}

/// The app icon (rounded square, three bars) with its blue-to-green fade,
/// breathing gently while work is in progress.
private struct AnimatedLogo: View {
    let working: Bool
    @State private var phase = false

    var body: some View {
        RoundedRectangle(cornerRadius: 24, style: .continuous)
            .fill(LinearGradient(colors: phase ? [blue, green] : [green, blue],
                                 startPoint: .topLeading, endPoint: .bottomTrailing))
            .overlay {
                VStack(spacing: 10) {
                    ForEach(0..<3, id: \.self) { _ in
                        Capsule().fill(.white).frame(width: 50, height: 11)
                    }
                }
            }
            .shadow(color: blue.opacity(0.35), radius: phase ? 14 : 6, y: 4)
            .scaleEffect(working && phase ? 1.04 : 1)
            .onAppear {
                withAnimation(.easeInOut(duration: 1.5).repeatForever(autoreverses: true)) { phase = true }
            }
            .accessibilityLabel("Mini Bionic")
    }

    private var blue: Color { Color(nsColor: IconPalette.running.from) }
    private var green: Color { Color(nsColor: IconPalette.running.to) }
}
