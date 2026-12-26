import SwiftUI

func demoMeters(at now: Date = Date()) -> [Meter] {
    func limit(_ label: String, _ percent: Double, hours: Double, scoped: Bool = false) -> Limit {
        Limit(label: label, percent: percent, resetsAt: now + hours * 3600 + 30, scoped: scoped)
    }
    return [
        Meter(
            id: "personal", provider: .claude, home: nil,
            reading: Reading(
                subtitle: "personal@example.com",
                limits: [limit("5-hour", 34, hours: 2.2), limit("Week", 51, hours: 76), limit("Opus week", 22, hours: 76, scoped: true)],
                details: [("Extra usage", "Off")], fetchedAt: now)),
        Meter(
            id: "work", provider: .claude, home: "\(home)/.claude-work",
            reading: Reading(
                subtitle: "work@example.com",
                limits: [limit("5-hour", 78, hours: 1.1), limit("Week", 63, hours: 31), limit("Opus week", 40, hours: 31, scoped: true)],
                details: [("Extra usage", "On")], fetchedAt: now)),
        Meter(
            id: "codex", provider: .codex, home: nil,
            reading: Reading(
                subtitle: "codex@example.com", limits: [limit("Week", 18, hours: 118), limit("5-hour", 9, hours: 3.7)],
                details: [("Plan", "Plus")], fetchedAt: now)),
        Meter(
            id: "antigravity", provider: .antigravity, home: nil,
            reading: Reading(
                subtitle: "Gemini · Claude",
                limits: [
                    limit("Gemini 5-hour", 12, hours: 4.4), limit("Gemini week", 27, hours: 140),
                    limit("Claude 5-hour", 0, hours: 5), limit("Claude week", 6, hours: 140),
                ], fetchedAt: now)),
        Meter(
            id: "grok", provider: .grok, home: nil,
            reading: Reading(subtitle: "SuperGrok plan", limits: [limit("Week", 92, hours: 53)], fetchedAt: now)),
    ]
}

// ImageRenderer can't draw AppKit controls or scroll views; a window that is never shown can.
@MainActor func snapshot(to file: String, dark: Bool) throws {
    NSApplication.shared.setActivationPolicy(.prohibited)
    let panel = Panel(model: Model(demo: true), showsAll: true).background(Color(nsColor: .windowBackgroundColor))
    let view = NSHostingView(rootView: panel)
    let window = NSWindow(contentRect: .zero, styleMask: .borderless, backing: .buffered, defer: true)
    window.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
    window.colorSpace = .sRGB
    window.contentView = view
    // The panel measures its content first and takes its real height after that.
    for _ in 0..<2 {
        window.setContentSize(NSSize(width: view.fittingSize.width, height: view.fittingSize.height.rounded(.up)))
        RunLoop.main.run(until: Date() + 0.3)
    }
    let size = view.bounds.size
    guard
        let bitmap = NSBitmapImageRep(
            bitmapDataPlanes: nil, pixelsWide: Int(size.width * 2), pixelsHigh: Int(size.height * 2), bitsPerSample: 8,
            samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .calibratedRGB, bytesPerRow: 0, bitsPerPixel: 0
        )?.retagging(with: .sRGB)
    else { throw Failure(message: "no bitmap") }
    bitmap.size = size
    view.cacheDisplay(in: view.bounds, to: bitmap)
    guard let png = bitmap.representation(using: .png, properties: [:]) else { throw Failure(message: "no PNG") }
    try png.write(to: URL(fileURLWithPath: file))
}
