import SwiftUI

/// The full settings page, shown in its own window.
struct SettingsView: View {
    @EnvironmentObject private var monitor: CallMonitor
    @EnvironmentObject private var browsers: BrowserAccess
    @EnvironmentObject private var updater: UpdaterViewModel
    @State private var draftURL = ""

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                header
                section("Home Assistant") { webhook }
                section("What counts as a call") { apps }
                if !browsers.states.isEmpty {
                    section("Browser access") { browserRows }
                }
                section("General") { general }
            }
            .padding(.horizontal, 24)
            .padding(.top, 40)
            .padding(.bottom, 24)
        }
        .scrollIndicators(.never)
        .frame(minWidth: 520, minHeight: 480)
        .background(.black)
        .environment(\.colorScheme, .dark)
        .tint(Style.accent)
        .onAppear {
            draftURL = monitor.webhookURLString
            browsers.refresh()
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            browsers.refresh()
        }
    }

    private var header: some View {
        HStack(spacing: 14) {
            BeaconMark(showsDot: monitor.activeApp != nil)
                .fill(monitor.activeApp == nil ? .white : Style.live)
                .frame(width: 36, height: 36)
                .frame(width: 60, height: 60)
                .background(Style.tile, in: .rect(cornerRadius: 16, style: .continuous))
            VStack(alignment: .leading, spacing: 3) {
                Text("Beacon").font(.system(size: 22, weight: .bold))
                Text("\(monitor.status.title) · Version \(version)")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(Style.secondary)
            }
        }
        .foregroundStyle(.white)
    }

    private var version: String {
        Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "–"
    }

    // MARK: Home Assistant

    private var trimmedURL: String { draftURL.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var hasChanges: Bool { trimmedURL != monitor.webhookURLString }
    private var canSave: Bool { hasChanges && (trimmedURL.isEmpty || CallMonitor.isValidWebhook(trimmedURL)) }

    @ViewBuilder private var webhook: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Webhook URL").font(.system(size: 13, weight: .semibold))
            HStack(spacing: 8) {
                TextField("Webhook URL", text: $draftURL,
                          prompt: Text(verbatim: "http://homeassistant.local:8123/api/webhook/…"))
                    .textFieldStyle(.plain)
                    .labelsHidden()
                    .font(.system(size: 12).monospaced())
                    .padding(.horizontal, 12)
                    .frame(height: 34)
                    .background(.white.opacity(0.08), in: .rect(cornerRadius: 10, style: .continuous))
                    .onSubmit(save)
                Button("Save", action: save)
                    .buttonStyle(PillStyle(fill: Style.accent.opacity(0.75)))
                    .disabled(!canSave)
            }
            if hasChanges, !canSave {
                caption("Enter a full address that starts with http:// or https://", color: Style.warning)
            } else {
                caption(monitor.webhookStatus.text(hasURL: !monitor.webhookURLString.isEmpty),
                        color: monitor.webhookStatus.color)
            }
        }
        .tile()

        VStack(alignment: .leading, spacing: 10) {
            Text("Send a test event").font(.system(size: 13, weight: .semibold))
            HStack(spacing: 8) {
                Button("Call started") { monitor.sendTest(active: true) }
                    .buttonStyle(PillStyle(fill: Style.live.opacity(0.7)))
                Button("Call ended") { monitor.sendTest(active: false) }
                    .buttonStyle(PillStyle())
            }
            .disabled(monitor.webhookURLString.isEmpty || hasChanges)
            caption(hasChanges ? "Save the URL to test it."
                    : "This changes your real display. Your actual status is sent again after \(Int(CallMonitor.testDuration)) seconds.")
        }
        .tile()
    }

    private func save() {
        guard canSave else { return }
        monitor.saveWebhook(draftURL)
        draftURL = monitor.webhookURLString
    }

    // MARK: Apps and browsers

    private var apps: some View {
        rows(CallApp.allCases) { app in
            Image(systemName: app.symbolName)
                .foregroundStyle(monitor.enabledApps.contains(app) ? Style.accent : Style.secondary)
                .frame(width: 24)
            VStack(alignment: .leading, spacing: 2) {
                Text(app.name).font(.system(size: 13, weight: .semibold))
                caption(app == .meet ? "In your browser" : "In the app or your browser")
            }
            Spacer()
            Toggle(app.name, isOn: Binding {
                monitor.enabledApps.contains(app)
            } set: { on in
                if on { monitor.enabledApps.insert(app) } else { monitor.enabledApps.remove(app) }
            })
            .toggleStyle(.switch)
            .labelsHidden()
        }
    }

    @ViewBuilder private var browserRows: some View {
        rows(browsers.states.map(\.browser)) { browser in
            let access = browsers.states.first { $0.browser == browser }?.access ?? .notRunning
            Text(browser.name).font(.system(size: 13, weight: .semibold))
            Spacer()
            switch access {
            case .allowed:
                Label("Allowed", systemImage: "checkmark.circle.fill")
                    .font(.system(size: 12, weight: .medium)).foregroundStyle(Style.good)
            case .notAsked:
                Button("Allow…") { browsers.request(browser) }.buttonStyle(PillStyle())
            case .denied:
                Button("Open System Settings") {
                    NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Automation")!)
                }.buttonStyle(PillStyle())
            case .notRunning:
                Button("Open \(browser.name) to set up") { open(browser) }.buttonStyle(PillStyle())
            }
        }
        caption("Calls in a browser tab can only be told apart by the tab's address. Beacon checks addresses only while that browser is using your mic, and never saves or sends them.")
            .padding(.horizontal, 4)
    }

    private func open(_ browser: Browser) {
        guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: browser.bundleID) else { return }
        Task {
            _ = try? await NSWorkspace.shared.openApplication(at: url, configuration: .init())
            browsers.request(browser)
        }
    }

    // MARK: General

    private var general: some View {
        VStack(spacing: 12) {
            HStack {
                Text("Open at login").font(.system(size: 13, weight: .semibold))
                Spacer()
                Toggle("Open at login", isOn: Binding { monitor.launchAtLogin } set: { monitor.setLaunchAtLogin($0) })
                    .toggleStyle(.switch)
                    .labelsHidden()
            }
            divider
            HStack {
                Text("Updates").font(.system(size: 13, weight: .semibold))
                Spacer()
                Button("Check for updates…") { updater.checkForUpdates() }
                    .buttonStyle(PillStyle())
                    .disabled(!updater.canCheckForUpdates)
            }
        }
        .tile()
    }

    // MARK: Building blocks

    private var divider: some View {
        Rectangle().fill(.white.opacity(0.08)).frame(height: 1)
    }

    private func section(_ title: String, @ViewBuilder content: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: Style.gap) {
            Text(title)
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(Style.secondary)
                .padding(.leading, 4)
                .accessibilityAddTraits(.isHeader)
            content()
        }
        .foregroundStyle(.white)
    }

    private func rows<Item: Identifiable>(_ items: [Item], @ViewBuilder row: @escaping (Item) -> some View) -> some View {
        VStack(spacing: 12) {
            ForEach(Array(items.enumerated()), id: \.element.id) { index, item in
                if index > 0 { divider }
                HStack(spacing: 10) { row(item) }.frame(minHeight: 28)
            }
        }
        .tile()
    }

    private func caption(_ text: String, color: Color = Style.secondary) -> some View {
        Text(text)
            .font(.system(size: 11, weight: .medium))
            .foregroundStyle(color)
            .fixedSize(horizontal: false, vertical: true)
    }
}
