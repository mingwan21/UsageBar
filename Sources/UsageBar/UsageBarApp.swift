import AppKit
import Combine
import SwiftUI

@main
@MainActor
struct UsageBarMain {
    static func main() {
        let app = NSApplication.shared
        let args = CommandLine.arguments

        // `--snapshot <dir>` renders the popover and the menu bar graphic to PNG files,
        // then quits. For checking layout.
        if let i = args.firstIndex(of: "--snapshot"), i + 1 < args.count {
            app.setActivationPolicy(.prohibited)
            let dir = URL(fileURLWithPath: args[i + 1])
            Task { await Snapshot.run(into: dir) }
            app.run()
            return
        }

        let delegate = AppDelegate()
        app.delegate = delegate
        app.setActivationPolicy(.accessory)
        withExtendedLifetime(delegate) { app.run() }
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private let store = UsageStore()
    private var statusItem: NSStatusItem!
    private let popover = NSPopover()
    private var subscriptions = Set<AnyCancellable>()

    func applicationDidFinishLaunching(_ notification: Notification) {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        if let button = statusItem.button {
            button.imagePosition = .imageOnly
            button.target = self
            button.action = #selector(togglePopover(_:))
        }

        let host = NSHostingController(rootView: PopoverView(store: store))
        host.sizingOptions = [.preferredContentSize]
        popover.contentViewController = host
        popover.behavior = .transient

        // @Published emits before the property changes, so use the emitted values.
        Publishers.CombineLatest4(store.$claude, store.$codex, store.$showClaudeInMenuBar, store.$showCodexInMenuBar)
            .sink { [weak self] claude, codex, showClaude, showCodex in
                self?.updateIcon(MenuBarIcon.entries(claude: claude, codex: codex,
                                                     showClaude: showClaude, showCodex: showCodex))
            }
            .store(in: &subscriptions)

        store.start()
    }

    private func updateIcon(_ entries: [MenuBarIcon.Entry]) {
        statusItem.button?.image = MenuBarIcon.image(entries)
        let text = MenuBarIcon.accessibilityText(entries)
        statusItem.button?.toolTip = text
        statusItem.button?.setAccessibilityLabel(text)
    }

    @objc private func togglePopover(_ sender: Any?) {
        if popover.isShown {
            popover.performClose(sender)
            return
        }
        guard let button = statusItem.button else { return }
        store.refresh()
        popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
        popover.contentViewController?.view.window?.makeKey()
        NSApp.activate()
    }
}

// MARK: - Snapshot mode

@MainActor
enum Snapshot {
    static func run(into dir: URL) async {
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let store = UsageStore()
        await store.scanLogs()
        let now = Date()

        for (scheme, name, appearance, background) in [
            (ColorScheme.light, "popover-light.png", NSAppearance.Name.aqua, Color.white),
            (ColorScheme.dark, "popover-dark.png", NSAppearance.Name.darkAqua, Color(white: 0.16)),
        ] {
            NSAppearance(named: appearance)?.performAsCurrentDrawingAppearance {
                let view = PopoverView(store: store)
                    .background(background)
                    .environment(\.colorScheme, scheme)
                let renderer = ImageRenderer(content: view)
                renderer.scale = 2
                if let image = renderer.nsImage { write(image, to: dir.appendingPathComponent(name)) }
            }
        }

        let entries = MenuBarIcon.entries(claude: store.claude, codex: store.codex,
                                          showClaude: store.showClaudeInMenuBar,
                                          showCodex: store.showCodexInMenuBar, now: now)
        let icon = MenuBarIcon.image(entries)
        let canvas = NSImage(size: NSSize(width: icon.size.width + 16, height: 24), flipped: false) { rect in
            NSColor(white: 0.93, alpha: 1).setFill()
            rect.fill()
            icon.draw(in: NSRect(x: 8, y: 3, width: icon.size.width, height: icon.size.height))
            return true
        }
        write(canvas, to: dir.appendingPathComponent("menubar.png"), scale: 4)

        print("claude:", store.claude.limits.map { "5h \($0.fiveHour?.percent ?? -1)% week \($0.weekly?.percent ?? -1)% at \($0.observedAt)" } ?? (store.claude.message ?? "none"))
        print("codex:", store.codex.limits.map { "5h \($0.fiveHour?.percent ?? -1)% week \($0.weekly?.percent ?? -1)% at \($0.observedAt)" } ?? "none")
        for d in store.days { print(Fmt.axis(d.day), d.tool, d.tokens) }
        exit(0)
    }

    private static func write(_ image: NSImage, to url: URL, scale: CGFloat = 1) {
        let size = NSSize(width: image.size.width * scale, height: image.size.height * scale)
        guard let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(size.width), pixelsHigh: Int(size.height),
                                         bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                                         colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0) else { return }
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
        image.draw(in: NSRect(origin: .zero, size: size))
        NSGraphicsContext.restoreGraphicsState()
        try? rep.representation(using: .png, properties: [:])?.write(to: url)
    }
}
