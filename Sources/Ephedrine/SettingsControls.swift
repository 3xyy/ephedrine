import SwiftUI
import ServiceManagement
import UniformTypeIdentifiers
import UserNotifications
import EphedrineCore

/// "Spotify" for com.spotify.client, else the bundle id.
func appName(_ bundleID: String) -> String {
    guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) else { return bundleID }
    return FileManager.default.displayName(atPath: url.path).replacingOccurrences(of: ".app", with: "")
}

/// What a setting shows besides its fixed text (core SettingsCatalog.swift):
/// the state of the Mac right now, in place of the short or the long line.
struct SettingLive {
    var short: String?
    var more: String?
    var warning = false
    var disabled = false
}

extension SettingsContent {
    // ── The page's own lines ──

    func intro(_ p: SettingsPage) -> String {
        func both(_ b: (headline: String, sentence: String)) -> String { b.headline + ". " + b.sentence }
        switch p {
        case .sleep: return both(SettingsBanners.sleep(enabled: settings.enabled, finishMode: settings.finishMode,
                                                       waitSeconds: Int(controller.effectiveGraceSeconds()), powerMode: settings.powerMode,
                                                       awakeOnCharger: settings.awakeOnCharger))
        case .lid:
            let b = lidBanner
            return b.action == nil ? b.headline + ". " + b.sentence : p.intro
        case .general: return controller.latestRelease == nil ? both(aboutLines) : ""
        default: return p.intro
        }
    }

    private var aboutLines: (headline: String, sentence: String) {
        SettingsBanners.about(version: appVersion, latest: controller.latestRelease?.version, checksForUpdates: settings.checkForUpdates)
    }

    private var lidBanner: (headline: String, sentence: String, action: SettingsBanners.LidAction?) {
        SettingsBanners.lid(setupOK: controller.lidSetupOK, lowPowerSetupNeeded: controller.lowPowerSetupNeeded, whileClaude: settings.lidWhileClaude,
                            keepAwakeOn: settings.enabled, claudeCanHoldLid: controller.claudeCanHoldLid)
    }

    /// Only for what's happening now and for something to do.
    func banner(_ p: SettingsPage) -> SettingsBanner? {
        switch p {
        case .now:
            return SettingsBanner(symbol: p.symbol, headline: controller.statusText(),
                                  sentence: [controller.nextText(), controller.lidStatusText(), controller.batteryText()].compactMap { $0 }.joined(separator: "\n"))
        case .lid:
            let b = lidBanner
            guard let a = b.action else { return nil }
            return SettingsBanner(symbol: p.symbol, headline: b.headline, sentence: b.sentence,
                                  action: (title: a == .setUp ? "Set up…" : "Re-run setup…", handler: { controller.setupLid() }))
        case .general:
            guard controller.latestRelease != nil else { return nil }
            return SettingsBanner(symbol: "arrow.down.circle", headline: aboutLines.headline, sentence: aboutLines.sentence,
                                  action: (title: "See what's new…", handler: { controller.openLatestRelease() }))
        default: return nil
        }
    }

    /// Settings with nothing to do on this Mac. The search still finds tmux's.
    func hiddenSettings(searching: Bool) -> Set<SettingID> {
        var out: Set<SettingID> = []
        if searching || ui.page == .limits, !agentHookStates().contains(where: { $0.agent == .codex && $0.state != .absent }) { out.insert(.codexUsage) }
        if !searching, settings.tmuxTargets.isEmpty { out.formUnion([.tmuxOutage, .tmuxEnter]) }
        return out
    }

    // ── Each row's state ──

    func live(_ id: SettingID) -> SettingLive {
        let noLid = SettingLive(short: "Needs the setup under Lid closed first.", disabled: true)
        switch id {
        case .whenFinished: return .init(short: settings.finishMode.tip)
        case .sleepOnPower: return .init(short: settings.powerMode.tip)
        case .batteryPause: return .init(disabled: settings.batteryFloor >= lidOnlyPluggedIn)
        case .chargerScreen: return .init(disabled: !settings.awakeOnCharger)
        case .chargerLid: return controller.lidSetupOK ? .init(disabled: !settings.awakeOnCharger) : noLid
        case .lidSetup:
            return controller.lidSetupOK && !controller.lowPowerSetupNeeded ? .init(short: "Done. Ephedrine may switch sleep off.") : .init()
        case .lidWork, .lidLock, .lidMute, .lidPauseApps, .lidDocker, .lidBrowser, .lidCap: return controller.lidSetupOK ? .init() : noLid
        case .lidHeat: return controller.lidSetupOK ? .init(short: "Right now: \(thermalStateText()). macOS gives apps a level, not degrees.") : noLid
        case .lidRemote: return controller.lidSetupOK ? .init(disabled: !settings.lidWhileClaude) : noLid
        case .lidKeyboard:
            guard controller.lidSetupOK else { return noLid }
            return KeyboardBacklight.shared.refusal == nil ? .init() : .init(short: "This macOS version doesn't let apps do that.", disabled: true)
        case .lidLowPower:
            guard controller.lidSetupOK else { return noLid }
            return controller.lowPowerSetupNeeded ? .init(short: "Needs the setup under Lid closed once more.", warning: true) : .init()
        case .leavingRunning:
            return .init(more: AppController.awayKeepRunning.map(appName).filter { !$0.contains(".") }.sorted().joined(separator: ", ")
                         + ". Plus any browser, terminals and editors that can host an agent, and call apps.")
        case .leavingKeep: return .init(short: settings.awayKeepRunning.isEmpty ? "Nothing added." : "")
        case .retry: return .init(short: settings.autoContinueMode.tip)
        case .agentCodex, .agentOpenCode:
            let s = agentHookStates().first { $0.agent == (id == .agentCodex ? .codex : .opencode) }?.state
            return .init(short: s?.label, warning: s == .needsSetup)
        case .cmux: return .init(short: controller.cmuxStatus, warning: controller.settingsAttention.contains(.connections))
        case .hotspot: return controller.hotspotName.isEmpty ? .init() : .init(short: controller.hotspotStatus)
        case .tmux: return settings.tmuxTargets.isEmpty ? .init() : .init(short: settings.tmuxTargets.count == 1 ? "1 pane." : "\(settings.tmuxTargets.count) panes.")
        case .tmuxOutage, .tmuxEnter: return settings.tmuxTargets.isEmpty ? .init(short: "Add a tmux pane first.", disabled: true) : .init()
        case .quietHours: return .init(disabled: !settings.soundsOn)
        case .appNap:
            return settings.appNapOffForAgents && !appNapInstalledNames.isEmpty
                ? .init(more: id.info.more + " Applies to: " + appNapInstalledNames.joined(separator: ", ") + ".") : .init()
        case .keyOpenMenu, .keyNeedsYou, .keyMessages, .keyLeaving, .keyStayAwake, .keyKeepAwake, .keySettings:
            guard let a = id.shortcutAction, controller.hotkeys.taken.contains(a) else { return .init() }
            return .init(short: "Another app already uses this one, so it does nothing here. Pick another.", warning: true)
        default: return id.soundEvent == nil ? .init() : .init(disabled: !settings.soundsOn)
        }
    }

    // ── Each row's control ──

    /// No `default`: a new setting doesn't build until it has its control.
    func control(_ id: SettingID) -> AnyView {
        switch id {
        case .stayAwake: return number(.stayAwake, stayAwake)
        case .leavingNow: return button(controller.awayMode ? "I'm back" : "I'm leaving", .primary, awayAction)
        case .stopWaiting: return button("Stop waiting") { controller.resetIdle() }

        case .agentsWork: return toggle($settings.enabled)
        case .background: return number(.background, $settings.backgroundLimit)
        case .terminalScreen: return toggle($settings.keepAwakeClaudeWorking)
        case .detectTerminal, .detectMonitor, .detectSSH, .detectTransfer, .detectAgents: return toggle(detector(id.detectorKey ?? ""))
        case .displaySleep: return toggle($settings.allowDisplaySleep)

        case .whenFinished: return choice($settings.finishMode, FinishMode.allCases, \.label)
        case .waitBeforeSleep:
            return number(.grace(displayMins: controller.displaySleepMins, fallback: Int(settings.gracePeriod)), Binding(
                get: { settings.graceUseSystem ? -1 : Int(settings.gracePeriod) },
                set: { v in
                    if v < 0 { settings.graceUseSystem = true }
                    else { settings.graceUseSystem = false; settings.gracePeriod = Double(v) }
                }))
        case .sleepOnPower: return choice($settings.powerMode, PowerMode.allCases, \.label)

        case .batteryFloor: return number(.batteryFloor, $settings.batteryFloor)
        case .batteryPause: return toggle($settings.batteryPauseClaude)
        case .lowPowerBelow: return number(.lowPowerFloor, $settings.lowPowerFloor)
        case .chargerAwake: return toggle($settings.awakeOnCharger)
        case .chargerScreen: return toggle($settings.chargerScreenOn)
        case .chargerLid: return toggle($settings.chargerLid)

        case .lidWork: return toggle($settings.lidWhileClaude)
        case .lidSetup: return AnyView(lidSetupButtons)
        case .lidLock: return toggle($settings.lidLockOnClose)
        case .lidMute: return toggle($settings.lidMute)
        case .lidKeyboard: return toggle($settings.lidKeyboardOff)
        case .lidLowPower: return toggle($settings.lowPowerOnLidShut)
        case .lidPauseApps: return toggle($settings.lidPauseApps)
        case .lidDocker: return toggle($settings.lidDockerRule)
        case .lidRemote: return toggle($settings.lidRemoteCheckIn)
        case .lidBrowser: return toggle($settings.browserThrottleWarning)
        case .lidHeat: return choice($settings.lidHeatLimit, [.warm, .hot, .veryHot]) { $0 == .warm ? "Warm" : $0 == .hot ? "Hot" : "Very hot" }
        case .lidCap: return number(.lidCap, $settings.lidClosedCap)

        case .leavingRunning: return AnyView(EmptyView())
        case .leavingKeep: return button("Add app…") { chooseApps(settings.addKeepRunning) }
        case .leavingPause: return button("Add app…") { chooseApps(settings.addAlwaysPause) }

        case .retry: return choice($settings.autoContinueMode, AutoContinueMode.allCases, \.label)
        case .needsYou: return toggle($settings.notifyNeedsYou)
        case .agentCodex, .agentOpenCode: return AnyView(EmptyView())

        case .messagesOpen: return button("Open") { controller.openMessages() }
        case .messagesBrowser:
            return AnyView(HStack(spacing: 8) {
                if MessagesServer.shared.isOn { button("Close") { MessagesServer.shared.stop() } }
                button("Open") { controller.openMessagesInBrowser() }
            })
        case .messagesCount: return toggle($settings.messagesCount)
        case .messagesDays: return number(.messagesDays, $settings.messagesDays)

        case .pauseSession: return number(.pauseLevel, $settings.pauseAtSession)
        case .pauseWeek: return number(.pauseLevel, $settings.pauseAtWeek)
        case .resumeAfterLimit: return toggle($settings.autoResumeLimit)
        case .usageAlert: return number(.usageAlert, $settings.usageAlert)
        case .usageInMenuBar: return choice($settings.menuBarUsage, MenuBarUsage.allCases, \.label)
        case .codexUsage: return toggle($settings.codexUsage)

        case .cmux:
            let b = SettingsBanners.cmuxBadge(controller.cmuxRowState)   // connected: the row's line says so already
            return setUp(.cmux, badge: b.tone == .ok ? nil : b, done: controller.cmuxSavedState != .missing)
        case .hotspot:
            let b = SettingsBanners.hotspotBadge(name: controller.hotspotName, saved: controller.hotspotSavedState)
            return setUp(.hotspot, badge: b, done: !controller.hotspotName.isEmpty)
        case .tmux: return setUp(.tmux, badge: nil, done: !settings.tmuxTargets.isEmpty)
        case .tmuxOutage: return number(.outage, Binding(get: { Int(settings.outageNudgeSeconds) }, set: { settings.outageNudgeSeconds = Double($0) }))
        case .tmuxEnter: return toggle($settings.tmuxPressEnter)
        case .keepPasswords: return toggle($settings.keepPasswordsAcrossUpdates)

        case .soundsOn: return toggle($settings.soundsOn)
        case .quietHours: return toggle($settings.soundsQuietOn)
        case .soundNeedsYou, .soundSessionDone, .soundAllDone, .soundSleepSoon, .soundBattery, .soundUsage, .soundAttention:
            return id.soundEvent.map { AnyView(soundPicker($0)) } ?? AnyView(EmptyView())

        case .iconColors: return choice($settings.menuBarIconStyle, MenuBarIconStyle.allCases, \.label)
        case .keyOpenMenu, .keyNeedsYou, .keyMessages, .keyLeaving, .keyStayAwake, .keyKeepAwake, .keySettings:
            return id.shortcutAction.map { AnyView(recorder($0)) } ?? AnyView(EmptyView())
        case .shortcutReset: return button("Reset to defaults") { settings.shortcuts.reset() }

        case .openAtLogin: return toggle(openAtLogin)
        case .updates: return toggle($settings.checkForUpdates)
        case .appNap: return toggle($settings.appNapOffForAgents)
        case .permNotifications: return status(ui.notifications)
        case .permTerminal: return status(terminalControlStatus(tabs: controller.terminalTabsSeen, error: controller.terminalScanError))
        case .setupWindow: return button("Open setup…") { controller.openSetup() }
        case .log: return button("Open log…") { controller.openLogs() }
        case .report:
            return AnyView(HStack(spacing: 8) {
                Button(savedLabelVisible(savedAt: ui.reportCopiedAt, now: now) ? "Copied" : "Copy details") { controller.copyBugReport { ui.reportCopiedAt = Date() } }
                Button("New issue…") { controller.reportProblem() }
            }.buttonStyle(SettingsButtonStyle(.secondary)))
        case .version: return status(appVersion)
        }
    }

    private func toggle(_ on: Binding<Bool>) -> AnyView { AnyView(Toggle("", isOn: on).toggleStyle(ClayToggleStyle())) }
    private func number(_ f: ValueField, _ v: Binding<Int>) -> AnyView { AnyView(ValueFieldView(f, value: v)) }
    private func status(_ s: String) -> AnyView { AnyView(Text(s).font(.system(size: 13)).foregroundStyle(SettingsColors.secondaryText)) }
    private func button(_ title: String, _ kind: SettingsButtonStyle.Kind = .secondary, _ run: @escaping () -> Void) -> AnyView {
        AnyView(Button(title, action: run).buttonStyle(SettingsButtonStyle(kind)))
    }
    private func choice<T: Hashable>(_ v: Binding<T>, _ all: [T], _ label: @escaping (T) -> String) -> AnyView {
        AnyView(RowPicker(value: v, all: all, label: label))
    }

    /// The row that opens its own fields: the state, and "Set up…" or "Change…".
    private func setUp(_ id: SettingID, badge: (text: String, tone: SettingsBanners.Tone)?, done: Bool) -> AnyView {
        let open = ui.openSetUp.contains(id)
        return AnyView(HStack(spacing: 10) {
            if let badge { SettingsBadgeView(badge: SettingsBadge(badge.text, tone: badge.tone == .ok ? .ok : badge.tone == .warn ? .warn : .dim)) }
            Button(open ? "Close" : done ? "Change…" : "Set up…") { if open { ui.openSetUp.remove(id) } else { ui.openSetUp.insert(id) } }
                .buttonStyle(SettingsButtonStyle(.secondary))
        })
    }

    private var awayAction: () -> Void { controller.awayMode ? { controller.backChosen() } : { controller.leavingChosen() } }

    /// 0 off, -1 until it's turned off, else the seconds left, in whole minutes.
    private var stayAwake: Binding<Int> {
        Binding(get: {
            if controller.manualKeepAwake { return -1 }
            guard let until = controller.keepAwakeUntil else { return 0 }
            return max(60, Int((until.timeIntervalSinceNow / 60).rounded(.up)) * 60)
        }, set: { v in
            if v == 0 { controller.stopStayAwake() } else if v < 0 { controller.stayAwakeIndefinitely() } else { controller.stayAwake(seconds: TimeInterval(v)) }
        })
    }

    private func detector(_ key: String) -> Binding<Bool> {
        Binding(get: { settings.detectors.contains(key) }, set: { if $0 { settings.detectors.insert(key) } else { settings.detectors.remove(key) } })
    }

    private var openAtLogin: Binding<Bool> {
        Binding(get: { _ = ui.loginChanged; return SMAppService.mainApp.status == .enabled }, set: { on in
            do { if on { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() } }
            catch { logLine("login item toggle failed: \(error)") }
            ui.loginChanged += 1
        })
    }

    private var lidSetupButtons: some View {
        HStack(spacing: 8) {
            if !controller.lidSetupOK {
                Button("Set up…") { controller.setupLid() }.buttonStyle(SettingsButtonStyle(.primary))
            } else {
                if controller.lowPowerSetupNeeded { Button("Re-run setup…") { controller.setupLid() }.buttonStyle(SettingsButtonStyle(.primary)) }
                Button("Remove…") { controller.removeLidSetup() }.buttonStyle(SettingsButtonStyle(.secondary))
            }
        }
    }

    private func soundPicker(_ event: SoundEvent) -> some View {
        let chosen = settings.sound(for: event)
        // A chosen sound whose file is gone stays listed, so the picker shows what's set.
        let names = ui.soundNames.contains(chosen) || chosen.isEmpty ? ui.soundNames : [chosen] + ui.soundNames
        return HStack(spacing: 8) {
            RowPicker(value: Binding(get: { settings.sound(for: event) }, set: { settings.setSound($0, for: event); controller.previewSound($0) }),
                      all: [""] + names) { $0.isEmpty ? "None" : $0 }
            Button { controller.previewSound(chosen) } label: { Image(systemName: "play.fill") }
                .buttonStyle(SettingsButtonStyle())
                .disabled(chosen.isEmpty)
                .help("Play it")
                .accessibilityLabel("Play the sound for: \(event.label)")
        }
    }

    private func recorder(_ a: ShortcutAction) -> some View {
        let set = settings.shortcuts.shortcut(for: a)
        return HStack(spacing: 6) {
            ShortcutRecorder(shortcut: set, onChange: { settings.shortcuts.set($0, for: a) },
                             onRecording: { controller.hotkeys.setSuspended($0, by: "recording") })
                .frame(width: 150)
            Button { settings.shortcuts.set(nil, for: a) } label: { Image(systemName: "xmark.circle.fill") }
                .buttonStyle(.plain)
                .foregroundStyle(.secondary)
                .opacity(set == nil ? 0 : 1)
                .disabled(set == nil)
                .help("Clear this shortcut")
                .accessibilityLabel("Clear the shortcut for \(a.label)")
        }
    }

    func readNotificationState() async {
        let s = await UNUserNotificationCenter.current().notificationSettings()
        ui.notifications = s.authorizationStatus == .authorized ? "Allowed" : "Off, so the pre-sleep warning won't show"
    }

    // ── What opens under a row ──

    @ViewBuilder func extra(_ id: SettingID) -> some View {
        switch id {
        case .leavingKeep: appRows(settings.awayKeepRunning) { id in settings.awayKeepRunning.removeAll { $0 == id } }
        case .leavingPause: appRows(settings.alwaysPause) { id in settings.alwaysPause.removeAll { $0 == id } }
        case .quietHours: if settings.soundsQuietOn { quietTimes }
        case .iconColors: iconPreview
        case .cmux: if ui.openSetUp.contains(id) { cmuxFields }
        case .hotspot: if ui.openSetUp.contains(id) { hotspotFields }
        case .tmux: if ui.openSetUp.contains(id) { tmuxFields }
        default: EmptyView()
        }
    }

    private func appRows(_ ids: [String], remove: @escaping (String) -> Void) -> some View {
        ForEach(ids, id: \.self) { id in
            let name = appName(id)
            HStack {
                Text(name).font(.system(size: 13)).foregroundStyle(SettingsColors.secondaryText)
                Spacer()
                Button { remove(id) } label: { Image(systemName: "minus.circle").foregroundStyle(SettingsColors.secondaryText) }
                    .buttonStyle(.borderless)
                    .accessibilityLabel("Remove \(name)")
                    .help("Remove \(name)")
            }
            .padding(.leading, 12)
            .padding(.bottom, 7)
        }
    }

    /// Pick apps in /Applications and hand each one's bundle id to `add`.
    private func chooseApps(_ add: (String) -> Void) {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.application]
        panel.directoryURL = URL(fileURLWithPath: "/Applications")
        panel.allowsMultipleSelection = true
        guard panel.runModal() == .OK else { return }
        for url in panel.urls { if let id = Bundle(url: url)?.bundleIdentifier { add(id) } }
    }

    private var quietTimes: some View {
        /// A time of day for the picker, kept as minutes since midnight.
        func minutes(_ m: Binding<Int>) -> Binding<Date> {
            Binding(get: { Calendar.current.date(bySettingHour: m.wrappedValue / 60, minute: m.wrappedValue % 60, second: 0, of: Date()) ?? Date() },
                    set: { m.wrappedValue = minuteOfDay($0) })
        }
        return VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                Text("From").foregroundStyle(SettingsColors.secondaryText)
                DatePicker("Quiet hours from", selection: minutes($settings.soundsQuietFrom), displayedComponents: .hourAndMinute).labelsHidden()
                Text("until").foregroundStyle(SettingsColors.secondaryText)
                DatePicker("Quiet hours until", selection: minutes($settings.soundsQuietTo), displayedComponents: .hourAndMinute).labelsHidden()
            }
            .font(.system(size: 13))
            if settings.soundsQuietFrom == settings.soundsQuietTo {
                Text("The same time twice means no quiet hours.").font(.system(size: 11.5)).foregroundStyle(SettingsColors.warn)
            }
        }
        .padding(.bottom, 10)
    }

    private var iconPreview: some View {
        let s = settings.menuBarIconStyle
        return HStack(spacing: 14) {
            ForEach([("Awake", menuBarAwakeIcon(style: s)),
                     ("Lid session", menuBarSymbolIcon("laptopcomputer", tint: menuBarStateTint(style: s, away: false, lidSession: true))),
                     ("Away", menuBarSymbolIcon("figure.walk", tint: menuBarStateTint(style: s, away: true, lidSession: false))),
                     ("Idle", menuBarSymbolIcon("moon.zzz", tint: nil))], id: \.0) { name, img in
                if let img { Image(nsImage: img).help(name).accessibilityLabel(name) }
            }
        }
        .padding(.bottom, 10)
    }

    @ViewBuilder private var cmuxFields: some View {
        let saved = controller.cmuxSavedState
        SettingsFieldRow("Socket password") {
            SecureField(passwordFieldPlaceholder(saved, empty: "Socket password"), text: $ui.cmuxPassword)
                .settingsField()
                .onSubmit { if !ui.cmuxPassword.isEmpty { saveCmuxPassword() } }   // only Save removes one
        }
        SettingsActionBar(note: savedPasswordLine(saved), warning: saved == .unreadable) {
            SavedLabel(visible: savedLabelVisible(savedAt: ui.cmuxSavedAt, now: now))
            Button("Save", action: saveCmuxPassword).buttonStyle(SettingsButtonStyle(.primary))
        }
    }

    private func saveCmuxPassword() {
        let typed = !ui.cmuxPassword.isEmpty
        let ok = controller.saveCmuxPassword(ui.cmuxPassword)
        ui.cmuxPassword = ""
        if ok && typed { ui.cmuxSavedAt = Date() }
    }

    /// Shown with or without lid setup: joins run whenever Ephedrine holds the Mac awake.
    @ViewBuilder private var hotspotFields: some View {
        let saved = controller.hotspotSavedState
        SettingsFieldRow("Network name") { TextField("Network name", text: $ui.hotspotSSID).settingsField() }
        SettingsFieldRow("Password") {
            SecureField(passwordFieldPlaceholder(saved, empty: "Password"), text: $ui.hotspotPassword).settingsField().onSubmit(saveHotspot)
        }
        SettingsActionBar(note: savedPasswordLine(saved), warning: saved == .unreadable) {
            SavedLabel(visible: savedLabelVisible(savedAt: ui.hotspotSavedAt, now: now))
            if !controller.hotspotName.isEmpty {
                Button("Remove hotspot") {
                    controller.removeHotspot()
                    ui.hotspotSSID = ""; ui.hotspotPassword = ""; ui.hotspotMessage = ""
                }
                .buttonStyle(SettingsButtonStyle(.secondary))
            }
            Button("Save", action: saveHotspot).buttonStyle(SettingsButtonStyle(.primary))
        }
        if !ui.hotspotMessage.isEmpty { SettingsNote(ui.hotspotMessage, warning: true) }
        SettingsRow("Location",
                    subtitle: controller.locationStatus + ". macOS only shows apps Wi-Fi network names when Location is allowed. Ephedrine never reads your location. Set System Settings › Wi-Fi › Ask to join hotspots to Automatically.") {
            if !controller.location.allowed && !controller.location.restricted {
                Button("Open Location Services") { if let url = URL(string: locationServicesURL) { NSWorkspace.shared.open(url) } }
                    .buttonStyle(SettingsButtonStyle(.secondary))
            }
        }
    }

    private func saveHotspot() {
        ui.hotspotMessage = controller.saveHotspot(ssid: ui.hotspotSSID, password: ui.hotspotPassword) ?? ""
        ui.hotspotPassword = ""
        if ui.hotspotMessage.isEmpty { ui.hotspotSavedAt = Date() }
    }

    @ViewBuilder private var tmuxFields: some View {
        let typed = ui.tmuxTarget.trimmingCharacters(in: .whitespaces)
        ForEach(settings.tmuxTargets, id: \.self) { target in
            VStack(alignment: .leading, spacing: 4) {
                HStack {
                    Text(target).font(.system(size: 13)).foregroundStyle(SettingsColors.text)
                    Spacer()
                    Button("Remove") { settings.tmuxTargets.removeAll { $0 == target } }
                        .buttonStyle(SettingsButtonStyle(.secondary))
                        .accessibilityLabel("Remove \(target)")
                }
                command(tmuxMarkCommand(target))
            }
            .padding(.bottom, 8)
        }
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                TextField("Pane, like %3 or work:1.0", text: $ui.tmuxTarget).settingsField().onSubmit(addTmuxTarget)
                Button("Add", action: addTmuxTarget).buttonStyle(SettingsButtonStyle(.primary))
            }
            Text("Then run this in tmux, once:").font(.system(size: 11.5)).foregroundStyle(SettingsColors.tertiaryText)
            command(tmuxMarkCommand(typed.isEmpty ? "<pane>" : typed))
        }
        .padding(.bottom, 10)
    }

    private func command(_ s: String) -> some View {
        Text(s).font(.system(size: 11, design: .monospaced)).foregroundStyle(SettingsColors.tertiaryText).textSelection(.enabled)
    }

    private func addTmuxTarget() {
        settings.addTmuxTarget(ui.tmuxTarget)
        ui.tmuxTarget = ""
    }
}

/// A menu of choices that says its row's title to VoiceOver.
private struct RowPicker<T: Hashable>: View {
    @Binding var value: T
    let all: [T]
    let label: (T) -> String
    @Environment(\.settingsRowTitle) private var title

    var body: some View {
        Picker(title ?? "", selection: $value) { ForEach(all, id: \.self) { Text(label($0)).tag($0) } }
            .pickerStyle(.menu)
            .labelsHidden()
    }
}
