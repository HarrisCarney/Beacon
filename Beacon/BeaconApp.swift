import Combine
import SwiftUI

@main
struct BeaconApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate

    var body: some Scene {
        // Beacon draws its own windows. This scene is here for the standard menu,
        // which makes copy, paste and ⌘, work in the settings window.
        Settings { EmptyView() }
            .commands {
                CommandGroup(replacing: .appSettings) {
                    Button("Settings…") { delegate.openSettings() }.keyboardShortcut(",")
                }
            }
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    private let monitor = CallMonitor()
    private let browsers = BrowserAccess()
    private let updater = UpdaterViewModel()
    private var panel: PanelController?
    private var settings: SettingsWindow?
    private var cancellables: Set<AnyCancellable> = []

    func applicationDidFinishLaunching(_ notification: Notification) {
        let panel = PanelController(content: PanelView { [weak self] in self?.openSettings() }
            .environmentObject(monitor)
            .environmentObject(browsers))
        panel.onOpen = { [browsers] in browsers.refresh() }
        self.panel = panel

        // `objectWillChange` fires before the change, so read the status a tick later.
        monitor.objectWillChange
            .receive(on: RunLoop.main)
            .sink { [weak self] in self?.updateIcon() }
            .store(in: &cancellables)
        updateIcon()
        monitor.start()

        if monitor.webhookURLString.isEmpty { openSettings() }
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows: Bool) -> Bool {
        openSettings()
        return false
    }

    func applicationWillTerminate(_ notification: Notification) { monitor.stop() }

    func openSettings() {
        panel?.close()
        let window = settings ?? SettingsWindow(content: SettingsView()
            .environmentObject(monitor)
            .environmentObject(browsers)
            .environmentObject(updater))
        settings = window
        window.show()
    }

    private func updateIcon() { panel?.show(monitor.status) }
}
