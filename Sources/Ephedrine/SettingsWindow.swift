import SwiftUI
import EphedrineCore

extension AppController {
    /// The Settings pages with something to fix or see (SettingsAttention has the rules).
    var settingsAttention: Set<SettingsPage> {
        let a = SettingsAttention.evaluate(lidSetupOK: lidSetupOK, lowPowerSetupNeeded: lowPowerSetupNeeded,
                                           cmux: cmuxRowState, updateAvailable: latestRelease != nil)
        var out: Set<SettingsPage> = []
        if a.lid { out.insert(.lid) }
        if a.claude { out.insert(.connections) }
        if a.about { out.insert(.general) }
        return out
    }
}

/// View state for the settings window. SwiftUI's @State is a compiler macro
/// whose plugin ships with Xcode only, so with just the Command Line Tools
/// (how Homebrew builds Ephedrine) it doesn't compile. Keep view state in an
/// object the window controller owns instead; CI rejects @State in Sources.
final class SettingsUI: ObservableObject {
    @Published var page: SettingsPage = .now
    @Published var query = ""                 // typed in the search; not empty = the results show instead of the page
    @Published var openMore: Set<SettingID> = []     // "More" pressed
    @Published var openSetUp: Set<SettingID> = []    // the fields of cmux, tmux and the hotspot
    @Published var loginChanged = 0           // bumped after a toggle so it redraws right away
    @Published var notifications = "Checking…"
    @Published var cmuxPassword = ""          // typed in Connections › cmux, cleared once saved to the keychain
    @Published var hotspotSSID = ""           // typed in Connections › iPhone hotspot, filled from the saved name when the window opens
    @Published var hotspotPassword = ""       // cleared once saved to the keychain
    @Published var hotspotMessage = ""        // why the last Save did nothing
    @Published var cmuxSavedAt: Date?         // when Save last worked, for the 4-second "Saved" label
    @Published var hotspotSavedAt: Date?
    @Published var reportCopiedAt: Date?
    @Published var tmuxTarget = ""            // typed in Connections › tmux, cleared once added
    @Published var soundNames: [String] = []  // the sounds on this Mac, listed when the window opens
}

/// Show one of our windows in front, focused, on the Space the owner is looking at.
/// Ephedrine is a menu-bar app, so another app is active when the window opens, and
/// NSApp.activate() only asks that app to step aside: after ⌘, in the status menu the
/// window came up unfocused behind cmux (macOS 27). The older call still takes focus.
/// The behaviour flags bring a window left open on another desktop over to this one,
/// full-screen apps included, rather than leaving it there or switching Spaces.
func bringForward(_ w: NSWindow) {
    w.collectionBehavior.formUnion([.moveToActiveSpace, .fullScreenAuxiliary])
    w.makeKeyAndOrderFront(nil)
    NSApp.activate(ignoringOtherApps: true)
}

/// One window, created on first use and reused.
final class SettingsWindowController: NSObject, NSWindowDelegate {
    private var window: NSWindow?
    private let clock = SettingsClock()
    private let ui = SettingsUI()

    func show(settings: AppSettings, controller: AppController, page: SettingsPage? = nil, setUp: SettingID? = nil) {
        if let page { ui.page = page; ui.query = "" }
        if let setUp { ui.openSetUp.insert(setUp) }
        ui.soundNames = installedSoundNames()
        if ui.hotspotSSID.isEmpty { ui.hotspotSSID = settings.hotspotSSID }
        if window == nil {
            let host = NSHostingController(rootView: SettingsView(settings: settings, controller: controller, clock: clock, ui: ui))
            host.sizingOptions = []   // the window's sizes below rule, not the view's (it would add the title bar to the minimum)
            let w = NSWindow(contentViewController: host)
            w.title = "Ephedrine Settings"   // not drawn, but Mission Control and VoiceOver use it
            // The content runs under the title bar, so the traffic lights sit on the sidebar.
            w.styleMask = [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView]
            w.titlebarAppearsTransparent = true
            w.titleVisibility = .hidden
            w.setContentSize(NSSize(width: 900, height: 700))
            // The smallest size. AppKit takes the window's limits from the content's
            // constraints (it resets contentMinSize to them on layout), so say it there.
            host.view.widthAnchor.constraint(greaterThanOrEqualToConstant: 820).isActive = true
            host.view.heightAnchor.constraint(greaterThanOrEqualToConstant: 620).isActive = true
            w.isReleasedWhenClosed = false
            w.delegate = self
            w.center()
            window = w
        }
        clock.start()
        if let window { bringForward(window) }
    }

    // The window is only hidden on close (reused next time), so stop the live
    // refresh so nothing re-reads controller state while nobody's looking.
    func windowWillClose(_ notification: Notification) {
        window?.makeFirstResponder(nil)   // a number still being typed is saved
        clock.stop()
        ui.cmuxPassword = ""   // a typed but unsaved password doesn't wait in memory for the next open
        ui.hotspotPassword = ""
        ui.query = ""
    }
}

/// Ticks once a second while the settings window is open so the live panes
/// re-read controller state. A plain scheduled Timer runs in the default
/// run-loop mode, so it also pauses while a picker's menu is open.
final class SettingsClock: ObservableObject {
    @Published var now = Date()
    private var timer: Timer?
    func start() {
        guard timer == nil else { return }
        now = Date()
        timer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in self?.now = Date() }
    }
    func stop() { timer?.invalidate(); timer = nil }
}

/// "Saved" with a checkmark, shown next to a Save button for a few seconds.
struct SavedLabel: View {
    let visible: Bool
    var body: some View {
        if visible {
            HStack(spacing: 4) {
                Image(systemName: "checkmark").font(.system(size: 10, weight: .bold))
                Text("Saved").font(.system(size: 11.5))
            }
            .foregroundStyle(SettingsColors.ok)
            .accessibilityElement(children: .combine)
        }
    }
}
