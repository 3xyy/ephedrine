import SwiftUI
import EphedrineCore

/// A number you type or pick from a list (rules in core ValueField.swift). It's
/// saved on Return, on a pick, or when you leave the field, never while you
/// type: "8" on the way to "80" would pause the agents.
struct ValueFieldView: NSViewRepresentable {
    let field: ValueField
    @Binding var value: Int
    @Environment(\.settingsRowTitle) private var title
    @Environment(\.isEnabled) private var enabled

    init(_ field: ValueField, value: Binding<Int>) { self.field = field; _value = value }

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeNSView(context: Context) -> NSComboBox {
        let box = NSComboBox()
        box.completes = false
        box.delegate = context.coordinator
        box.target = context.coordinator
        box.action = #selector(Coordinator.entered(_:))
        box.font = .systemFont(ofSize: 13)
        box.numberOfVisibleItems = 8
        return box
    }

    func updateNSView(_ box: NSComboBox, context: Context) {
        context.coordinator.parent = self
        if box.objectValues as? [String] != field.choices {
            box.removeAllItems()
            box.addItems(withObjectValues: field.choices)
        }
        box.isEnabled = enabled
        box.setAccessibilityLabel(title)
        // Settings redraws every second: what's being typed stays.
        if box.currentEditor() == nil, box.stringValue != field.text(value) { context.coordinator.show(field.text(value), in: box) }
    }

    /// Another tab was opened while something was typed: that's leaving the field too.
    static func dismantleNSView(_ box: NSComboBox, coordinator: Coordinator) {
        if box.currentEditor() != nil { coordinator.save(box, complain: false) }
        box.delegate = nil
    }

    func sizeThatFits(_ proposal: ProposedViewSize, nsView box: NSComboBox, context: Context) -> CGSize? {
        let widest = (field.choices + [field.text(value)]).map { ($0 as NSString).size(withAttributes: [.font: NSFont.systemFont(ofSize: 13)]).width }.max() ?? 0
        return CGSize(width: min(max(widest + 40, 110), 300), height: box.intrinsicContentSize.height)
    }

    final class Coordinator: NSObject, NSComboBoxDelegate {
        var parent: ValueFieldView
        private var popover: NSPopover?
        private var shown = ""   // the text we last put there
        init(_ p: ValueFieldView) { parent = p }

        @objc func entered(_ box: NSComboBox) { save(box, complain: true) }

        func controlTextDidEndEditing(_ note: Notification) {
            if let box = note.object as? NSComboBox { save(box, complain: true) }
        }

        func comboBoxSelectionDidChange(_ note: Notification) {
            // The text changes only after this.
            guard let box = note.object as? NSComboBox, box.indexOfSelectedItem >= 0,
                  let picked = box.itemObjectValue(at: box.indexOfSelectedItem) as? String else { return }
            DispatchQueue.main.async { [weak self] in box.stringValue = picked; self?.save(box, complain: false) }
        }

        func controlTextDidChange(_ note: Notification) { popover?.close(); popover = nil }

        /// Esc: what was saved comes back.
        func control(_ control: NSControl, textView: NSTextView, doCommandBy command: Selector) -> Bool {
            guard command == #selector(NSResponder.cancelOperation(_:)) else { return false }
            textView.string = parent.field.text(parent.value)
            control.window?.makeFirstResponder(nil)
            return true
        }

        func save(_ box: NSComboBox, complain: Bool) {
            let typed = box.stringValue
            // Only what was changed: a timer counts down while its field is focused,
            // and leaving it would set the old time again.
            guard typed != shown else { return }
            if let v = parent.field.parse(typed) {
                if v != parent.value { parent.value = v }
                show(parent.field.text(v), in: box)
            } else {
                show(parent.field.text(parent.value), in: box)
                if complain { explain(box) }
            }
        }

        func show(_ text: String, in box: NSComboBox) {
            shown = text
            box.stringValue = text
            box.currentEditor()?.string = text
        }

        private func explain(_ box: NSComboBox) {
            guard box.window != nil, popover == nil else { return }
            let p = NSPopover()
            p.behavior = .transient
            p.contentViewController = NSHostingController(rootView: Text(parent.field.hint).font(.system(size: 12)).padding(10).frame(maxWidth: 280).fixedSize(horizontal: false, vertical: true))
            p.show(relativeTo: box.bounds, of: box, preferredEdge: .maxY)
            popover = p
            NSAccessibility.post(element: box, notification: .announcementRequested, userInfo: [.announcement: parent.field.hint])
        }
    }
}
