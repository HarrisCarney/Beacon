import AppKit
import Combine
import ServiceManagement

enum BeaconStatus: Equatable {
    case paused
    case idle
    case onCall(CallApp)
}

/// Result of the most recent webhook POST, shown in the panel and in Settings so
/// a bad URL is obvious instead of failing silently.
enum WebhookStatus: Equatable {
    case never
    case sending
    case delivered(Date)
    case failed(String)
}

/// Turns what `CallDetector` sees into one steady on/off state and reports it to
/// Home Assistant.
final class CallMonitor: ObservableObject {
    @Published private(set) var activeApp: CallApp?
    @Published private(set) var callStarted: Date?
    @Published private(set) var webhookStatus: WebhookStatus = .never
    @Published private(set) var launchAtLogin: Bool

    @Published var isEnabled: Bool {
        didSet {
            guard isEnabled != oldValue else { return }
            defaults.set(isEnabled, forKey: "isEnabled")
            if isEnabled {
                lastSentState = nil
                evaluate()
                if pendingChange == nil { report() }
            } else {
                // Don't leave Home Assistant stuck "on" while paused.
                settle(on: nil)
            }
        }
    }

    @Published var enabledApps: Set<CallApp> {
        didSet {
            guard enabledApps != oldValue else { return }
            defaults.set(enabledApps.map(\.rawValue).sorted(), forKey: "enabledApps")
            evaluate()
        }
    }

    @Published private(set) var webhookURLString: String

    var status: BeaconStatus {
        guard isEnabled else { return .paused }
        return activeApp.map(BeaconStatus.onCall) ?? .idle
    }

    /// How long a test event stays in effect before the real state is sent again.
    static let testDuration: TimeInterval = 10

    /// Apps open and close the mic a few times while a call connects. Settle the
    /// signal so Home Assistant sees one clean change. Ending waits longer, which
    /// also covers moving from one call app straight to another.
    private static let startDelay: TimeInterval = 0.75
    private static let endDelay: TimeInterval = 3

    private let defaults = UserDefaults.standard
    private let detector = CallDetector()
    private var lastSentState: Bool?
    private var pendingApp: CallApp?
    private var pendingChange: DispatchWorkItem?
    private var testReset: DispatchWorkItem?

    init() {
        isEnabled = defaults.object(forKey: "isEnabled") as? Bool ?? true
        webhookURLString = defaults.string(forKey: "webhookURL") ?? ""
        launchAtLogin = SMAppService.mainApp.status == .enabled
        let saved = defaults.stringArray(forKey: "enabledApps")
        enabledApps = saved.map { Set($0.compactMap(CallApp.init(rawValue:))) } ?? Set(CallApp.allCases)
    }

    func start() {
        detector.onChange = { [weak self] in self?.evaluate() }
        detector.start()
        // Bring Home Assistant in line at launch, in case it was left on.
        if pendingChange == nil { report() }
    }

    /// Sends a final "off" on quit. Blocks briefly, since the app is closing anyway.
    func stop() {
        guard lastSentState == true, let request = request(active: false) else { return }
        let done = DispatchSemaphore(value: 0)
        URLSession.shared.dataTask(with: request) { _, _, _ in done.signal() }.resume()
        _ = done.wait(timeout: .now() + 2)
    }

    // MARK: Detection

    private func evaluate() {
        guard isEnabled else { return }
        let found = detector.activeCall(among: enabledApps)
        if pendingChange != nil, found == pendingApp { return }
        pendingChange?.cancel()
        pendingChange = nil
        guard found != activeApp else { return }

        pendingApp = found
        let change = DispatchWorkItem { [weak self] in self?.settle(on: found) }
        pendingChange = change
        let delay = found == nil ? Self.endDelay : Self.startDelay
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: change)
    }

    private func settle(on app: CallApp?) {
        pendingChange?.cancel()
        pendingChange = nil
        if app == nil {
            callStarted = nil
        } else if activeApp == nil {
            callStarted = Date()
        }
        activeApp = app
        report()
    }

    // MARK: Webhook

    static func isValidWebhook(_ string: String) -> Bool { webhookURL(from: string) != nil }

    private static func webhookURL(from string: String) -> URL? {
        guard let url = URL(string: string.trimmingCharacters(in: .whitespacesAndNewlines)),
              url.scheme == "http" || url.scheme == "https", url.host() != nil else { return nil }
        return url
    }

    func saveWebhook(_ string: String) {
        webhookURLString = string.trimmingCharacters(in: .whitespacesAndNewlines)
        defaults.set(webhookURLString, forKey: "webhookURL")
        webhookStatus = .never
        lastSentState = nil
        report()
    }

    /// Sends a real event so the whole chain can be checked, then puts the true
    /// state back so a test can't leave the display stuck.
    func sendTest(active: Bool) {
        testReset?.cancel()
        let reset = DispatchWorkItem { [weak self] in
            self?.testReset = nil
            self?.report()
        }
        testReset = reset
        send(active: active, test: true)
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.testDuration, execute: reset)
    }

    private func report() {
        let active = activeApp != nil
        // During a test, the reset sends whatever is true by then.
        guard testReset == nil, active != lastSentState, !webhookURLString.isEmpty else { return }
        send(active: active)
    }

    private func request(active: Bool, test: Bool = false) -> URLRequest? {
        guard let url = Self.webhookURL(from: webhookURLString) else { return nil }
        var request = URLRequest(url: url, timeoutInterval: 10)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        var body: [String: Any] = [
            "state": active ? "on" : "off",
            "timestamp": ISO8601DateFormatter().string(from: Date()),
        ]
        if test { body["test"] = true }
        request.httpBody = try? JSONSerialization.data(withJSONObject: body)
        return request
    }

    private func send(active: Bool, test: Bool = false) {
        guard let request = request(active: active, test: test) else {
            webhookStatus = .failed("Add a valid webhook URL first")
            return
        }
        lastSentState = active
        webhookStatus = .sending
        Task {
            do {
                let (_, response) = try await URLSession.shared.data(for: request)
                let code = (response as? HTTPURLResponse)?.statusCode ?? 0
                guard (200..<300).contains(code) else {
                    return fail("Home Assistant returned HTTP \(code)")
                }
                webhookStatus = .delivered(Date())
            } catch {
                fail(error.localizedDescription)
            }
        }
    }

    private func fail(_ message: String) {
        webhookStatus = .failed(message)
        // Unknown what Home Assistant has now, so let the next change send again.
        lastSentState = nil
    }

    // MARK: Login item

    func setLaunchAtLogin(_ on: Bool) {
        do {
            if on { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
        } catch {
            NSLog("Beacon login item error: \(error)")
        }
        // Read it back, so the switch always shows what macOS actually did.
        launchAtLogin = SMAppService.mainApp.status == .enabled
    }
}
