import AppKit
import SwiftUI

/// `MiniBionic --snapshot <folder>` writes the panel and the icon colors as PNGs, then quits.
/// Used to check the layout without clicking the menu bar.
@MainActor
enum Snapshot {
    static var folder: URL? {
        let args = CommandLine.arguments
        guard let index = args.firstIndex(of: "--snapshot"), index + 1 < args.count else { return nil }
        return URL(fileURLWithPath: args[index + 1])
    }

    static func write(store: Store, updater: Updater, to folder: URL) async {
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        await store.refresh()
        await updater.check()
        if CommandLine.arguments.contains("--fake-update") { updater.pretendAvailable("1.1.0") }

        let host = NSHostingView(rootView: PanelView(store: store, updater: updater))
        host.frame.size = host.fittingSize
        let window = NSWindow(contentRect: host.frame, styleMask: .borderless, backing: .buffered, defer: false)
        window.contentView = host
        host.layoutSubtreeIfNeeded()
        if let rep = host.bitmapImageRepForCachingDisplay(in: host.bounds) {
            host.cacheDisplay(in: host.bounds, to: rep)
            try? rep.representation(using: .png, properties: [:])?.write(to: folder.appendingPathComponent("panel.png"))
        }

        let welcome = NSHostingView(rootView: InstallerView(mode: .welcome, store: store, updater: updater,
                                                            isUpdate: true, done: {}, openPanel: {}, revealAll: true))
        welcome.frame.size = welcome.fittingSize
        if let rep = welcome.bitmapImageRepForCachingDisplay(in: welcome.bounds) {
            welcome.cacheDisplay(in: welcome.bounds, to: rep)
            try? rep.representation(using: .png, properties: [:])?.write(to: folder.appendingPathComponent("welcome.png"))
        }
        AppIconArt.write(to: folder.appendingPathComponent("AppIcon-1024.png"))
        let working = StatusIcon.image(color: IconPalette.lightBlue, spinnerAngle: -0.6)
        if let tiff = working.tiffRepresentation, let rep = NSBitmapImageRep(data: tiff) {
            try? rep.representation(using: .png, properties: [:])?.write(to: folder.appendingPathComponent("icon-working.png"))
        }
        for (name, fade) in [("running", IconPalette.running), ("down", IconPalette.down)] {
            for step in 0..<4 {
                let color = IconPalette.color(fade, at: fade.period * Double(step) / 8)
                let icon = StatusIcon.image(color: color)
                if let tiff = icon.tiffRepresentation, let rep = NSBitmapImageRep(data: tiff) {
                    try? rep.representation(using: .png, properties: [:])?
                        .write(to: folder.appendingPathComponent("icon-\(name)-\(step).png"))
                }
            }
        }
    }
}

/// The Finder / DMG icon: the menu bar shape, large, on a blue-to-green tile.
enum AppIconArt {
    static func write(to url: URL, pixels: Int = 1024) {
        let size = CGFloat(pixels)
        guard let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: pixels, pixelsHigh: pixels,
                                         bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                                         colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0) else { return }
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
        let tile = NSRect(x: size * 0.1, y: size * 0.1, width: size * 0.8, height: size * 0.8)
        let shape = NSBezierPath(roundedRect: tile, xRadius: size * 0.19, yRadius: size * 0.19)
        NSGradient(starting: IconPalette.running.from, ending: IconPalette.running.to)?.draw(in: shape, angle: -55)
        NSColor.white.setFill()
        let barWidth = tile.width * 0.53, barHeight = tile.height * 0.113
        let left = tile.minX + (tile.width - barWidth) / 2
        for index in 0..<3 {
            let y = tile.midY - barHeight / 2 + CGFloat(index - 1) * tile.height * 0.19
            NSBezierPath(roundedRect: NSRect(x: left, y: y, width: barWidth, height: barHeight),
                         xRadius: barHeight / 2, yRadius: barHeight / 2).fill()
        }
        NSGraphicsContext.restoreGraphicsState()
        try? rep.representation(using: .png, properties: [:])?.write(to: url)
    }
}
