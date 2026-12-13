import AppKit
import SwiftUI

/// `MiniBionic --screenshots <folder>` writes the README images at 2x, then quits.
@MainActor
enum Screenshots {
    static var folder: URL? {
        let args = CommandLine.arguments
        guard let index = args.firstIndex(of: "--screenshots"), index + 1 < args.count else { return nil }
        return URL(fileURLWithPath: args[index + 1])
    }

    static let scale: CGFloat = 2
    /// A thin gray outline and rounded corners, so each image's edges and size are clear on any page.
    static let cornerRadius: CGFloat = 14
    static let borderColor = NSColor(white: 0.78, alpha: 1)

    static func write(store: Store, updater: Updater, to folder: URL) async {
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        await store.refresh()
        let parts = Updater.currentVersion.parts + [0, 0]
        let next = "\(parts[0]).\(parts[1] + 1).0"

        updater.pretendIdle()
        render(PanelView(store: store, updater: updater), "panel", folder)
        updater.pretendAvailable(next)
        render(PanelView(store: store, updater: updater), "panel-update", folder)
        render(InstallerView(mode: .welcome, store: store, updater: updater, isUpdate: false,
                             done: {}, openPanel: {}, revealAll: true), "welcome", folder)
        updater.pretendWorking(.verifying, to: next)
        render(InstallerView(mode: .updating, store: store, updater: updater, isUpdate: true,
                             done: {}, openPanel: {}), "updating", folder)
        writeMenuBarStrip(to: folder.appendingPathComponent("menubar-icons.png"))
        AppIconArt.write(to: folder.appendingPathComponent("app-icon.png"), pixels: 512)
    }

    /// Renders a SwiftUI view to PNG at 2x.
    private static func render<V: View>(_ view: V, _ name: String, _ folder: URL) {
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        let framed = view
            .environment(\.colorScheme, .light)
            .clipShape(shape)
            .overlay(shape.strokeBorder(Color(nsColor: borderColor), lineWidth: 1))
        let host = NSHostingView(rootView: framed)
        host.appearance = NSAppearance(named: .aqua)
        host.frame.size = host.fittingSize
        let window = NSWindow(contentRect: host.frame, styleMask: .borderless, backing: .buffered, defer: false)
        window.contentView = host
        host.layoutSubtreeIfNeeded()
        guard let rep = NSBitmapImageRep(bitmapDataPlanes: nil,
                                         pixelsWide: Int(host.bounds.width * scale),
                                         pixelsHigh: Int(host.bounds.height * scale),
                                         bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                                         colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0) else { return }
        rep.size = host.bounds.size
        host.cacheDisplay(in: host.bounds, to: rep)
        try? rep.representation(using: .png, properties: [:])?.write(to: folder.appendingPathComponent("\(name).png"))
    }

    /// The three icon states side by side on a light and a dark menu bar.
    private static func writeMenuBarStrip(to url: URL) {
        let states: [(String, NSImage)] = [
            ("Running", StatusIcon.image(color: IconPalette.color(IconPalette.running, at: 0.7))),
            ("Working", StatusIcon.image(color: IconPalette.lightBlue, spinnerAngle: -0.6)),
            ("Down", StatusIcon.image(color: IconPalette.color(IconPalette.down, at: 0))),
        ]
        let cell = NSSize(width: 150, height: 34), width = cell.width * CGFloat(states.count)
        let size = NSSize(width: width, height: cell.height * 2 + 26)
        let image = NSImage(size: size, flipped: true) { _ in
            let bars = NSRect(x: 0.5, y: 0.5, width: width - 1, height: cell.height * 2 - 1)
            let outline = NSBezierPath(roundedRect: bars, xRadius: 10, yRadius: 10)
            NSGraphicsContext.saveGraphicsState()
            outline.addClip()
            for (row, dark) in [false, true].enumerated() {
                let y = CGFloat(row) * cell.height
                (dark ? NSColor(white: 0.13, alpha: 1) : NSColor(white: 0.96, alpha: 1)).setFill()
                NSRect(x: 0, y: y, width: width, height: cell.height).fill()
                for (index, state) in states.enumerated() {
                    let icon = state.1
                    let origin = NSPoint(x: CGFloat(index) * cell.width + (cell.width - icon.size.width) / 2,
                                         y: y + (cell.height - icon.size.height) / 2)
                    icon.draw(in: NSRect(origin: origin, size: icon.size))
                }
            }
            NSGraphicsContext.restoreGraphicsState()
            borderColor.setStroke()
            outline.lineWidth = 1
            outline.stroke()
            let style = NSMutableParagraphStyle(); style.alignment = .center
            for (index, state) in states.enumerated() {
                (state.0 as NSString).draw(in: NSRect(x: CGFloat(index) * cell.width, y: cell.height * 2 + 6,
                                                      width: cell.width, height: 18),
                                           withAttributes: [.font: NSFont.systemFont(ofSize: 12, weight: .medium),
                                                            .foregroundColor: NSColor(white: 0.35, alpha: 1),
                                                            .paragraphStyle: style])
            }
            return true
        }
        guard let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(size.width * scale),
                                         pixelsHigh: Int(size.height * scale), bitsPerSample: 8, samplesPerPixel: 4,
                                         hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
                                         bytesPerRow: 0, bitsPerPixel: 0) else { return }
        rep.size = size
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
        image.draw(in: NSRect(origin: .zero, size: size))
        NSGraphicsContext.restoreGraphicsState()
        try? rep.representation(using: .png, properties: [:])?.write(to: url)
    }
}
