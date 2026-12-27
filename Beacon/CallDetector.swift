import AppKit
import CoreAudio

/// The three services Beacon treats as a call.
enum CallApp: String, CaseIterable, Identifiable {
    case zoom, slack, meet

    var id: String { rawValue }

    var name: String {
        switch self {
        case .zoom: return "Zoom"
        case .slack: return "Slack"
        case .meet: return "Google Meet"
        }
    }

    var shortName: String { self == .meet ? "Meet" : name }

    var symbolName: String {
        switch self {
        case .zoom: return "video.fill"
        case .slack: return "number"
        case .meet: return "person.2.fill"
        }
    }

    /// Matches a native app by bundle ID, including its helper processes.
    static func native(bundleID: String) -> CallApp? {
        let id = bundleID.lowercased()
        if id.hasPrefix("us.zoom.") { return .zoom }
        if id.hasPrefix("com.tinyspeck.slackmacgap") { return .slack }
        return nil
    }

    /// Matches a site saved as its own Safari web app. That app only shows the one
    /// site, so the mic being open is enough, whatever page it started from.
    static func webApp(startURL: String) -> CallApp? {
        guard let host = URL(string: startURL)?.host()?.lowercased() else { return nil }
        if host == "meet.google.com" { return .meet }
        if host == "zoom.us" || host.hasSuffix(".zoom.us") { return .zoom }
        if host == "slack.com" || host.hasSuffix(".slack.com") { return .slack }
        return nil
    }

    /// Matches a browser tab that could be in a call. Landing pages don't count:
    /// a Meet tab needs a meeting code, and a Zoom tab must be the web client.
    static func web(url string: String) -> CallApp? {
        guard let url = URL(string: string), let host = url.host()?.lowercased() else { return nil }
        let path = url.path().lowercased()
        if host == "meet.google.com" {
            let isMeeting = path.range(of: #"^/([a-z]{3}-[a-z]{4}-[a-z]{3}|lookup/.+)"#,
                                       options: .regularExpression) != nil
            return isMeeting ? .meet : nil
        }
        if host == "zoom.us" || host.hasSuffix(".zoom.us") {
            return path.hasPrefix("/wc/") ? .zoom : nil
        }
        if host == "app.slack.com" { return .slack }
        return nil
    }
}

/// Works out which call app, if any, is using a microphone right now.
///
/// Core Audio (macOS 14.2+) publishes an object per audio process with an "is
/// running input" flag, so this reads *who* has the mic open without listening
/// to anything and without a microphone permission prompt.
final class CallDetector {
    var onChange: (() -> Void)?

    private var watched: Set<AudioObjectID> = []
    private var listener: AudioObjectPropertyListenerBlock?
    private var timer: Timer?

    func start() {
        let block: AudioObjectPropertyListenerBlock = { [weak self] _, _ in
            MainActor.assumeIsolated { self?.refresh() }
        }
        listener = block
        var list = Self.address(kAudioHardwarePropertyProcessObjectList)
        AudioObjectAddPropertyListenerBlock(AudioObjectID(kAudioObjectSystemObject), &list, .main, block)

        // Listeners make this instant. The slow timer is for what Core Audio can't
        // announce, like a browser that keeps the mic while you join a meeting.
        let timer = Timer(timeInterval: 3, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.refresh() }
        }
        timer.tolerance = 1
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
        refresh()
    }

    private func refresh() {
        let current = Set(Self.processObjects())
        for id in current.subtracting(watched) {
            var running = Self.address(kAudioProcessPropertyIsRunningInput)
            if let listener { AudioObjectAddPropertyListenerBlock(id, &running, .main, listener) }
        }
        watched = current
        onChange?()
    }

    /// The first enabled call app that has the mic open.
    func activeCall(among enabled: Set<CallApp>) -> CallApp? {
        guard !enabled.isEmpty else { return nil }
        for process in Self.processObjects() where Self.isRunningInput(process) {
            guard let owner = Self.owner(of: process) else { continue }
            if let app = CallApp.native(bundleID: owner.bundleID) {
                if enabled.contains(app) { return app }
                continue
            }
            if owner.bundleID.hasPrefix("com.apple.Safari.WebApp.") {
                if let start = Self.webAppURL(owner.app), let app = CallApp.webApp(startURL: start),
                   enabled.contains(app) { return app }
                continue
            }
            guard let browser = Browser.matching(bundleID: owner.bundleID) else { continue }
            let matches = Set(browser.tabURLs().compactMap { CallApp.web(url: $0) }).intersection(enabled)
            // Slack is often left open in a tab, so prefer the more specific two.
            if let app = [CallApp.meet, .zoom, .slack].first(where: matches.contains) { return app }
        }
        return nil
    }

    // MARK: Core Audio

    private static func address(_ selector: AudioObjectPropertySelector) -> AudioObjectPropertyAddress {
        AudioObjectPropertyAddress(mSelector: selector,
                                   mScope: kAudioObjectPropertyScopeGlobal,
                                   mElement: kAudioObjectPropertyElementMain)
    }

    private static func processObjects() -> [AudioObjectID] {
        let system = AudioObjectID(kAudioObjectSystemObject)
        var list = address(kAudioHardwarePropertyProcessObjectList)
        var size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(system, &list, 0, nil, &size) == noErr, size > 0 else { return [] }
        var ids = [AudioObjectID](repeating: 0, count: Int(size) / MemoryLayout<AudioObjectID>.size)
        guard AudioObjectGetPropertyData(system, &list, 0, nil, &size, &ids) == noErr else { return [] }
        return Array(ids.prefix(Int(size) / MemoryLayout<AudioObjectID>.size))
    }

    private static func isRunningInput(_ process: AudioObjectID) -> Bool {
        var running = address(kAudioProcessPropertyIsRunningInput)
        var value: UInt32 = 0
        var size = UInt32(MemoryLayout<UInt32>.size)
        return AudioObjectGetPropertyData(process, &running, 0, nil, &size, &value) == noErr && value != 0
    }

    // MARK: Which app owns the process

    private typealias ResponsiblePID = @convention(c) (pid_t) -> pid_t

    /// Browsers capture audio in a helper: Safari's is `com.apple.WebKit.GPU`, which
    /// Mail and others also use. macOS tracks which app a helper works for.
    private static let responsiblePID: ResponsiblePID? = {
        guard let symbol = dlsym(UnsafeMutableRawPointer(bitPattern: -2),
                                 "responsibility_get_pid_responsible_for_pid") else { return nil }
        return unsafeBitCast(symbol, to: ResponsiblePID.self)
    }()

    private static func owner(of process: AudioObjectID) -> (bundleID: String, app: NSRunningApplication?)? {
        var pidAddress = address(kAudioProcessPropertyPID)
        var pid: pid_t = 0
        var size = UInt32(MemoryLayout<pid_t>.size)
        guard AudioObjectGetPropertyData(process, &pidAddress, 0, nil, &size, &pid) == noErr else { return nil }

        for candidate in [responsiblePID?(pid), pid].compactMap({ $0 }) where candidate > 0 {
            if let app = NSRunningApplication(processIdentifier: candidate), let id = app.bundleIdentifier {
                return (id, app)
            }
        }
        // Helpers aren't always registered apps, but Core Audio still knows their ID.
        var idAddress = address(kAudioProcessPropertyBundleID)
        var bundleID: Unmanaged<CFString>?
        size = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
        guard AudioObjectGetPropertyData(process, &idAddress, 0, nil, &size, &bundleID) == noErr,
              let id = bundleID?.takeRetainedValue() as String?, !id.isEmpty else { return nil }
        return (id, nil)
    }

    /// Safari web apps ("Add to Dock") record the site they were made from.
    private static func webAppURL(_ app: NSRunningApplication?) -> String? {
        guard let url = app?.bundleURL, let info = Bundle(url: url)?.infoDictionary,
              let manifest = info["Manifest"] as? [String: Any] else { return nil }
        return manifest["start_url"] as? String
    }
}
