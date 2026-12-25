import SwiftUI
import AppKit
import EphedrineCore

/// A button that shows a shortcut and records a new one when clicked.
struct ShortcutRecorder: NSViewRepresentable {
    let shortcut: KeyShortcut?
    let onChange: (KeyShortcut?) -> Void
    let onRecording: (Bool) -> Void

    func makeNSView(context: Context) -> ShortcutRecorderButton {
        let b = ShortcutRecorderButton()
        update(b)
        return b
    }
    func updateNSView(_ b: ShortcutRecorderButton, context: Context) { update(b) }
    private func update(_ b: ShortcutRecorderButton) {
        b.onChange = onChange
        b.onRecording = onRecording
        if b.shortcut != shortcut { b.shortcut = shortcut }
    }
}

/// Click (or Space) to record: the next key press with its modifiers becomes
/// the shortcut. Esc cancels, Delete clears. A combination that isn't allowed
/// (shortcutAllowed) beeps and says what's missing. Global shortcuts are
/// suspended while it records, so pressing one records it instead of running it.
final class ShortcutRecorderButton: NSButton {
    var shortcut: KeyShortcut? { didSet { refreshTitle() } }
    var onChange: ((KeyShortcut?) -> Void)?
    var onRecording: ((Bool) -> Void)?
    private var recording = false {
        didSet {
            guard recording != oldValue else { return }
            refreshTitle()
            onRecording?(recording)
        }
    }
    private var hint: String?

    init() {
        super.init(frame: .zero)
        bezelStyle = .rounded
        setButtonType(.momentaryPushIn)
        target = self
        action = #selector(clicked)
        refreshTitle()
    }
    required init?(coder: NSCoder) { fatalError("not used") }

    override var acceptsFirstResponder: Bool { true }

    @objc private func clicked() {
        if recording { recording = false } else { recording = true; window?.makeFirstResponder(self) }
    }

    override func resignFirstResponder() -> Bool {
        recording = false
        return super.resignFirstResponder()
    }

    override func viewWillMove(toWindow newWindow: NSWindow?) {
        if newWindow == nil { recording = false }   // the window closed mid-recording
        super.viewWillMove(toWindow: newWindow)
    }

    override func keyDown(with e: NSEvent) {
        guard recording else { return super.keyDown(with: e) }
        record(e)
    }

    /// ⌘ combinations arrive here, not in keyDown.
    override func performKeyEquivalent(with e: NSEvent) -> Bool {
        guard recording, e.type == .keyDown else { return super.performKeyEquivalent(with: e) }
        record(e)
        return true
    }

    private func record(_ e: NSEvent) {
        let code = UInt32(e.keyCode)
        let mods = carbonModifiers(e.modifierFlags.intersection(.deviceIndependentFlagsMask))
        if code == 53 && mods == 0 { recording = false; return }                         // Esc: cancel
        if (code == 51 || code == 117) && mods == 0 { onChange?(nil); recording = false; return }   // Delete: clear
        guard shortcutAllowed(keyCode: code, modifiers: mods) else {
            NSSound.beep()
            hint = "Add two of ⌃ ⌥ ⌘"
            refreshTitle()
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { [weak self] in self?.hint = nil; self?.refreshTitle() }
            return
        }
        onChange?(KeyShortcut(keyCode: code, modifiers: mods))
        recording = false
    }

    private func refreshTitle() {
        if recording { title = hint ?? "Press keys…" } else { title = shortcut?.display ?? "Record shortcut" }
        setAccessibilityLabel(recording ? "Recording a shortcut" : "Shortcut: \(shortcut?.display ?? "none"). Click to change.")
    }
}
