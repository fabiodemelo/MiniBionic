import AppKit
import SwiftUI

/// Starts a menu-bar-only app: no windows, no Dock icon, no Settings window.
@main
enum MiniBionicMain {
    @MainActor private static let delegate = AppDelegate()

    @MainActor static func main() {
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        app.delegate = delegate
        app.run()
    }
}

/// Owns the menu bar item, its animated icon and the panel that opens from it.
@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private let store = Store()
    private let updater = Updater()
    private var statusItem: NSStatusItem!
    private let popover = NSPopover()
    private var animation: Timer?
    private let installer = InstallerWindow()
    private let started = Date()

    private static let framesPerSecond = 15.0
    private static let spinnerFrames = 12

    /// Opening the app again (Finder, Spotlight, after an update) shows the panel, not a window.
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if statusItem != nil, !popover.isShown { togglePanel() }
        return false
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        if let folder = Snapshot.folder {
            Task {
                await Snapshot.write(store: store, updater: updater, to: folder)
                NSApplication.shared.terminate(nil)
            }
            return
        }
        if let folder = Screenshots.folder {
            Task {
                await Screenshots.write(store: store, updater: updater, to: folder)
                NSApplication.shared.terminate(nil)
            }
            return
        }
        if CommandLine.arguments.contains("--update-now") {
            Task {
                await updater.check()
                await updater.installNow()
                print("update result: \(updater.phase)")
                NSApplication.shared.terminate(nil)
            }
            return
        }
        Task {
            guard await SingleInstance.claim() else {
                ActivityLog.write("another Mini Bionic is running: this copy quits")
                NSApplication.shared.terminate(nil)
                return
            }
            startMenuBar()
        }
    }

    private func startMenuBar() {
        SingleInstance.onSecondLaunch { [weak self] in
            guard let self, self.statusItem != nil, !self.popover.isShown else { return }
            self.togglePanel()
        }
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        statusItem.button?.action = #selector(togglePanel)
        statusItem.button?.target = self
        statusItem.button?.setAccessibilityLabel("Mini Bionic")

        popover.behavior = .transient
        // Always a white panel, even in dark mode.
        popover.appearance = NSAppearance(named: .aqua)
        popover.contentViewController = NSHostingController(rootView: PanelView(store: store, updater: updater))

        updater.onInstallStart = { [weak self] in self?.showInstaller(.updating) }
        updater.start()
        drawIcon()
        if InstallerWindow.isNewVersion { showInstaller(.welcome) }
        animation = Timer.scheduledTimer(withTimeInterval: 1 / Self.framesPerSecond, repeats: true) { _ in
            MainActor.assumeIsolated { self.drawIcon() }
        }
    }

    // MARK: - Icon frames, drawn once and swapped in by the timer

    private lazy var runningFrames = fadeFrames(IconPalette.running)
    private lazy var downFrames = fadeFrames(IconPalette.down)
    private lazy var workingFrames: [NSImage] = (0..<Self.spinnerFrames).map { step in
        StatusIcon.image(color: IconPalette.lightBlue,
                         spinnerAngle: -2 * .pi * CGFloat(step) / CGFloat(Self.spinnerFrames))
    }
    private var shownFrame: NSImage?

    private func fadeFrames(_ fade: IconPalette.Fade) -> [NSImage] {
        let count = Int(fade.period * Self.framesPerSecond)
        return (0..<count).map { step in
            StatusIcon.image(color: IconPalette.color(fade, at: fade.period * Double(step) / Double(count)))
        }
    }

    private func drawIcon() {
        let elapsed = Date().timeIntervalSince(started)
        let frame: NSImage
        let tip: String
        if !store.isHealthy {
            frame = pick(downFrames, period: IconPalette.down.period, elapsed: elapsed)
            tip = "Mini Bionic: Bionic is down"
        } else if store.isBusy {
            let step = Int(elapsed * Self.framesPerSecond) % workingFrames.count
            frame = workingFrames[step]
            tip = "Mini Bionic: a model is working"
        } else {
            frame = pick(runningFrames, period: IconPalette.running.period, elapsed: elapsed)
            tip = "Mini Bionic: Bionic is running"
        }
        guard frame !== shownFrame else { return }
        shownFrame = frame
        statusItem.button?.image = frame
        statusItem.button?.toolTip = tip
    }

    private func pick(_ frames: [NSImage], period: Double, elapsed: TimeInterval) -> NSImage {
        let position = elapsed.truncatingRemainder(dividingBy: period) / period
        return frames[min(frames.count - 1, Int(position * Double(frames.count)))]
    }

    /// Replaces the popover's see-through gray material with solid white, arrow included.
    private var popoverBackground: NSView?

    private func paintPopoverBackground() {
        guard popoverBackground == nil,
              let frameView = popover.contentViewController?.view.window?.contentView?.superview else { return }
        let background = SolidBackgroundView(frame: frameView.bounds)
        background.autoresizingMask = [.width, .height]
        frameView.addSubview(background, positioned: .below, relativeTo: nil)
        popoverBackground = background
    }

    private func showInstaller(_ mode: InstallerWindow.Mode) {
        popover.performClose(nil)
        installer.show(mode, store: store, updater: updater) { [weak self] in
            self?.togglePanel()
        }
    }

    @objc private func togglePanel() {
        guard let button = statusItem.button else { return }
        if popover.isShown {
            popover.performClose(nil)
        } else {
            popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
            popover.contentViewController?.view.window?.makeKey()
            paintPopoverBackground()
            store.loginItem.refresh()
            Task { await store.refresh() }
        }
    }
}

/// Fills the popover, arrow included, with solid white.
final class SolidBackgroundView: NSView {
    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
    }

    required init?(coder: NSCoder) { nil }

    override var wantsUpdateLayer: Bool { true }
    override func updateLayer() {
        layer?.backgroundColor = NSColor.white.cgColor
    }
}
