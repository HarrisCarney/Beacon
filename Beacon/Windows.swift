import AppKit
import SwiftUI

/// The menu bar icon and the panel under it. SwiftUI's own menu bar window can't
/// drop its system background and corners, so this is a custom panel.
final class PanelController: NSObject, NSWindowDelegate {
    private final class Panel: NSPanel {
        override var canBecomeKey: Bool { true }
        override func cancelOperation(_ sender: Any?) { close() }
    }

    var onOpen: (() -> Void)?

    private let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
    private let panel = Panel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel],
                              backing: .buffered, defer: true)
    private var clickMonitor: Any?
    private var closedAt = Date.distantPast

    init(content: some View) {
        super.init()
        let hosting = NSHostingView(rootView: content
            .background(PanelBackground())
            .onGeometryChange(for: CGSize.self, of: \.size) { [weak self] in self?.resize(to: $0) })
        hosting.sizingOptions = []
        panel.contentView = hosting
        panel.delegate = self
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.level = .popUpMenu
        panel.isReleasedWhenClosed = false
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        panel.setContentSize(hosting.fittingSize)

        item.button?.target = self
        item.button?.action = #selector(toggle)
        item.button?.sendAction(on: [.leftMouseDown, .rightMouseDown])
    }

    func show(_ status: BeaconStatus) {
        item.button?.image = status.menuBarImage
        item.button?.toolTip = "Beacon: \(status.title)"
    }

    @objc private func toggle() {
        // Clicking the icon first closes an open panel, so don't reopen it at once.
        if panel.isVisible { return panel.close() }
        guard Date().timeIntervalSince(closedAt) > 0.25 else { return }
        onOpen?()
        place(size: panel.frame.size)
        panel.makeKeyAndOrderFront(nil)
        clickMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] _ in
            MainActor.assumeIsolated { self?.panel.close() }
        }
    }

    func close() { panel.close() }

    func windowDidResignKey(_ notification: Notification) { panel.close() }

    func windowWillClose(_ notification: Notification) {
        closedAt = Date()
        clickMonitor.map(NSEvent.removeMonitor)
        clickMonitor = nil
    }

    private func resize(to size: CGSize) {
        guard size.height > 0, size != panel.frame.size else { return }
        if panel.isVisible { place(size: size) } else { panel.setContentSize(size) }
        panel.invalidateShadow()
    }

    private func place(size: CGSize) {
        guard let button = item.button, let window = button.window else { return }
        let icon = window.convertToScreen(button.convert(button.bounds, to: nil))
        let screen = (window.screen ?? NSScreen.main)?.visibleFrame ?? .zero
        let x = min(max(icon.midX - size.width / 2, screen.minX + 8), screen.maxX - size.width - 8)
        panel.setFrame(NSRect(x: x, y: icon.minY - size.height - 6, width: size.width, height: size.height),
                       display: true)
    }
}

/// Solid black at the top, fading to a blurred view of the desktop at the bottom.
struct PanelBackground: View {
    var body: some View {
        let shape = RoundedRectangle(cornerRadius: Style.panelRadius, style: .continuous)
        ZStack {
            Blur()
            shape.fill(LinearGradient(stops: [.init(color: .black.opacity(0.97), location: 0.45),
                                              .init(color: .black.opacity(0.55), location: 1)],
                                      startPoint: .top, endPoint: .bottom))
            shape.strokeBorder(.white.opacity(0.12))
        }
    }

    private struct Blur: NSViewRepresentable {
        func makeNSView(context: Context) -> NSVisualEffectView {
            let view = NSVisualEffectView()
            view.material = .hudWindow
            view.blendingMode = .behindWindow
            view.state = .active
            view.appearance = NSAppearance(named: .darkAqua)
            // The blur is drawn by the window server, which only respects a mask image.
            let radius = Style.panelRadius
            let mask = NSImage(size: NSSize(width: radius * 2 + 1, height: radius * 2 + 1), flipped: false) { rect in
                NSColor.black.setFill()
                NSBezierPath(roundedRect: rect, xRadius: radius, yRadius: radius).fill()
                return true
            }
            mask.capInsets = NSEdgeInsets(top: radius, left: radius, bottom: radius, right: radius)
            mask.resizingMode = .stretch
            view.maskImage = mask
            return view
        }

        func updateNSView(_ view: NSVisualEffectView, context: Context) {}
    }
}

final class SettingsWindow {
    private let window: NSWindow

    init(content: some View) {
        window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 580, height: 720),
                          styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
                          backing: .buffered, defer: true)
        window.title = "Beacon Settings"
        window.titleVisibility = .hidden
        window.titlebarAppearsTransparent = true
        window.appearance = NSAppearance(named: .darkAqua)
        window.backgroundColor = .black
        window.isReleasedWhenClosed = false
        window.contentView = NSHostingView(rootView: content)
        window.center()
    }

    func show() {
        NSApp.activate()
        window.makeKeyAndOrderFront(nil)
    }
}
