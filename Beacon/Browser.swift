import AppKit
import Combine

/// A browser whose open tabs Beacon can check. Only the addresses are read, only
/// while that browser is using the mic, and nothing is stored or sent.
struct Browser: Identifiable, Hashable {
    let bundleID: String
    let name: String

    var id: String { bundleID }

    static let supported = [
        Browser(bundleID: "com.apple.Safari", name: "Safari"),
        Browser(bundleID: "com.google.Chrome", name: "Google Chrome"),
        Browser(bundleID: "company.thebrowser.Browser", name: "Arc"),
        Browser(bundleID: "com.brave.Browser", name: "Brave"),
        Browser(bundleID: "com.microsoft.edgemac", name: "Microsoft Edge"),
        Browser(bundleID: "com.vivaldi.Vivaldi", name: "Vivaldi"),
    ]

    static var installed: [Browser] {
        supported.filter { NSWorkspace.shared.urlForApplication(withBundleIdentifier: $0.bundleID) != nil }
    }

    static func matching(bundleID: String) -> Browser? {
        supported.first { bundleID == $0.bundleID || bundleID.hasPrefix($0.bundleID + ".") }
    }

    var isRunning: Bool {
        !NSRunningApplication.runningApplications(withBundleIdentifier: bundleID).isEmpty
    }

    // MARK: Permission

    enum Access { case allowed, denied, notAsked, notRunning }

    var access: Access { Self.access(bundleID: bundleID, ask: false) }

    /// Shows macOS's "wants to control" prompt if it hasn't been answered yet.
    /// It blocks until answered, so it runs off the main thread.
    func requestAccess() async -> Access {
        let id = bundleID
        return await Task.detached { Self.access(bundleID: id, ask: true) }.value
    }

    private nonisolated static func access(bundleID: String, ask: Bool) -> Access {
        let target = NSAppleEventDescriptor(bundleIdentifier: bundleID)
        guard let descriptor = target.aeDesc else { return .notRunning }
        switch AEDeterminePermissionToAutomateTarget(descriptor, typeWildCard, typeWildCard, ask) {
        case noErr: return .allowed
        case OSStatus(errAEEventNotPermitted): return .denied
        case OSStatus(errAEEventWouldRequireUserConsent): return .notAsked
        default: return .notRunning
        }
    }

    // MARK: Tabs

    func tabURLs() -> [String] {
        // Never let a background check raise the prompt; Settings does that.
        guard isRunning, access == .allowed else { return [] }
        let source = """
        set found to {}
        with timeout of 2 seconds
            tell application id "\(bundleID)"
                repeat with w in windows
                    try
                        set end of found to URL of tabs of w
                    end try
                end repeat
            end tell
        end timeout
        return found
        """
        var error: NSDictionary?
        guard let result = NSAppleScript(source: source)?.executeAndReturnError(&error) else { return [] }
        return Self.strings(in: result)
    }

    /// The script answers with a list of tabs per window, so flatten it.
    private static func strings(in descriptor: NSAppleEventDescriptor) -> [String] {
        guard descriptor.descriptorType == typeAEList else {
            return descriptor.stringValue.map { [$0] } ?? []
        }
        guard descriptor.numberOfItems > 0 else { return [] }
        return (1...descriptor.numberOfItems).flatMap { index in
            descriptor.atIndex(index).map { strings(in: $0) } ?? []
        }
    }
}

/// Keeps track of which browsers Beacon may look at.
final class BrowserAccess: ObservableObject {
    @Published private(set) var states: [(browser: Browser, access: Browser.Access)] = []

    /// A running browser that hasn't been set up. One that was turned down on
    /// purpose isn't mentioned again; Settings still lists it.
    var needsAttention: Browser? {
        states.first { $0.access == .notAsked }?.browser
    }

    func refresh() {
        states = Browser.installed.map { ($0, $0.access) }
    }

    func request(_ browser: Browser) {
        Task {
            _ = await browser.requestAccess()
            refresh()
        }
    }
}
