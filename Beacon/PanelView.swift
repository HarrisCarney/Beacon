import SwiftUI

/// The panel that drops down from the menu bar.
struct PanelView: View {
    @EnvironmentObject private var monitor: CallMonitor
    @EnvironmentObject private var browsers: BrowserAccess
    var openSettings: () -> Void = {}

    var body: some View {
        VStack(spacing: Style.gap) {
            statusTile
            HStack(spacing: Style.gap) {
                ForEach(CallApp.allCases) { appTile($0) }
            }
            if monitor.isEnabled, let browser = browsers.needsAttention {
                accessTile(browser)
            }
            webhookTile
            bottomBar
        }
        .padding(Style.gap)
        .frame(width: 320)
        .environment(\.colorScheme, .dark)
    }

    private var statusTile: some View {
        HStack(spacing: 12) {
            BeaconMark(showsDot: isLive)
                .fill(isLive ? Style.live : .white.opacity(monitor.isEnabled ? 0.92 : 0.4))
                .frame(width: 34, height: 34)
                .frame(width: 54, height: 54)
                .background(isLive ? Style.live.opacity(0.18) : .white.opacity(0.08),
                            in: .rect(cornerRadius: 14, style: .continuous))
            VStack(alignment: .leading, spacing: 3) {
                Text(monitor.status.title)
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(.white)
                Text(detail)
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(Style.secondary)
            }
            Spacer(minLength: 0)
            if let started = monitor.callStarted {
                Text(started, style: .timer)
                    .font(.system(size: 15, weight: .semibold).monospacedDigit())
                    .foregroundStyle(Style.live)
                    .multilineTextAlignment(.trailing)
                    .frame(width: 70, alignment: .trailing)
            }
        }
        .tile(padding: 12)
    }

    private var isLive: Bool { monitor.activeApp != nil }

    private var detail: String {
        switch monitor.status {
        case .paused: return "Nothing is being reported"
        case .onCall(let app): return app.name
        case .idle:
            let names = CallApp.allCases.filter(monitor.enabledApps.contains).map(\.shortName)
            return names.isEmpty ? "No apps selected" : "Watching \(names.formatted(.list(type: .and)))"
        }
    }

    private func appTile(_ app: CallApp) -> some View {
        let isOn = monitor.enabledApps.contains(app)
        let color = monitor.activeApp == app ? Style.live : Style.accent
        return Button {
            monitor.enabledApps.formSymmetricDifference([app])
        } label: {
            VStack(spacing: 7) {
                Image(systemName: app.symbolName)
                    .font(.system(size: 18, weight: .semibold))
                    .frame(height: 22)
                Text(app.shortName)
                    .font(.system(size: 11, weight: .semibold))
            }
            .foregroundStyle(isOn ? color : .white.opacity(0.55))
            .frame(maxWidth: .infinity)
            .frame(height: 78)
            .background(isOn ? color.opacity(0.2) : Style.tile,
                        in: .rect(cornerRadius: Style.tileRadius, style: .continuous))
        }
        .buttonStyle(PressableStyle())
        .opacity(monitor.isEnabled ? 1 : 0.45)
        .help(isOn ? "\(app.name) calls are reported. Click to ignore them." : "\(app.name) calls are ignored. Click to report them.")
        .accessibilityLabel(app.name)
        .accessibilityAddTraits(isOn ? [.isToggle, .isSelected] : .isToggle)
    }

    private func accessTile(_ browser: Browser) -> some View {
        HStack(spacing: 10) {
            Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(Style.warning)
            Text("Can't see calls in \(browser.name) yet")
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(.white)
            Spacer(minLength: 0)
            Button("Fix", action: openSettings).buttonStyle(PillStyle())
        }
        .tile(Style.warning.opacity(0.14), padding: 10)
    }

    private var webhookTile: some View {
        HStack(spacing: 10) {
            Image(systemName: "house.fill")
                .font(.system(size: 13))
                .foregroundStyle(.white.opacity(0.85))
                .frame(width: 20)
            VStack(alignment: .leading, spacing: 2) {
                Text("Home Assistant")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(.white)
                Text(monitor.webhookStatus.text(hasURL: !monitor.webhookURLString.isEmpty))
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(monitor.webhookStatus.color)
                    .lineLimit(2)
            }
            Spacer(minLength: 0)
        }
        .tile()
    }

    private var bottomBar: some View {
        HStack {
            RoundButton(symbol: "power", label: "Quit Beacon") { NSApp.terminate(nil) }
            Spacer()
            HStack(spacing: 2) {
                modeButton("dot.radiowaves.left.and.right", "Watch for calls", enabled: true)
                modeButton("pause.fill", "Pause", enabled: false)
            }
            .padding(3)
            .background(.white.opacity(0.09), in: .capsule)
            Spacer()
            RoundButton(symbol: "slider.horizontal.3", label: "Settings", action: openSettings)
        }
        .padding(.top, 2)
    }

    private func modeButton(_ symbol: String, _ label: String, enabled: Bool) -> some View {
        let isSelected = monitor.isEnabled == enabled
        return Button { monitor.isEnabled = enabled } label: {
            Image(systemName: symbol)
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(.white.opacity(isSelected ? 1 : 0.55))
                .frame(width: 46, height: 30)
                .background(.white.opacity(isSelected ? 0.18 : 0), in: .capsule)
        }
        .buttonStyle(PressableStyle())
        .help(label)
        .accessibilityLabel(label)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}
