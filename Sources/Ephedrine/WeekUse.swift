import Cocoa
import EphedrineCore
import UserNotifications

// The menu's "This week by session" (WeekUse.swift in EphedrineCore does the
// adding up). The transcripts are read only when that submenu opens, off the
// main thread, and after the first time only what was added to them.

final class WeekUseReader {
    private let queue = DispatchQueue(label: "ephedrine.weekuse", qos: .utility)
    private var tally = UseTally()                 // these two only on `queue`
    private var offsets: [String: UInt64] = [:]
    private(set) var rows: [SessionUse]?           // main thread; nil until the first answer
    private(set) var reading = false

    /// Calls back on the main thread once `rows` is up to date.
    func refresh(claudeSince: Date, codexSince: Date, done: @escaping () -> Void) {
        guard !reading else { return }
        reading = true
        queue.async { [weak self] in
            guard let self = self else { return }
            let from = min(claudeSince, codexSince)
            for (path, session) in Self.files(since: from) {
                self.offsets[path] = readNewLines(path, from: self.offsets[path] ?? 0) { line in
                    if UseTally.wanted(line, agentForSession(session)) { self.tally.take(line, session: session) }
                }
            }
            self.tally.forget(before: from)
            let rows = self.tally.shares(.claude, since: claudeSince) + self.tally.shares(.codex, since: codexSince)
            DispatchQueue.main.async { self.rows = rows; self.reading = false; done() }
        }
    }

    /// Transcripts written to since then, the oldest first: a resumed session
    /// copies the old one's lines, and they count for the old one.
    private static func files(since: Date) -> [(path: String, session: String)] {
        var out: [(path: String, session: String, born: Date)] = []
        func look(in root: String, _ session: (String) -> String?) {
            let keys: [URLResourceKey] = [.contentModificationDateKey, .creationDateKey]
            guard let e = FileManager.default.enumerator(at: URL(fileURLWithPath: root), includingPropertiesForKeys: keys) else { return }
            for case let u as URL in e where u.pathExtension == "jsonl" {
                guard let v = try? u.resourceValues(forKeys: Set(keys)), let changed = v.contentModificationDate, changed >= since,
                      let sid = session(String(u.path.dropFirst(root.count + 1))) else { continue }
                out.append((u.path, sid, v.creationDate ?? changed))
            }
        }
        look(in: "\(home)/.claude/projects") { transcriptSession($0) }
        look(in: "\(home)/.codex/sessions") { codexRolloutSession(($0 as NSString).lastPathComponent) }
        return out.sorted { $0.born != $1.born ? $0.born < $1.born : $0.path < $1.path }.map { ($0.path, $0.session) }
    }
}

extension AppController {
    func weekUseMenuItem() -> NSMenuItem {
        let sub = NSMenu()
        sub.autoenablesItems = false
        sub.delegate = self
        weekMenu = sub
        fillWeekMenu()
        let holder = NSMenuItem(title: "This week by session", action: nil, keyEquivalent: "")
        holder.image = NSImage(systemSymbolName: "chart.pie", accessibilityDescription: nil)
        holder.submenu = sub
        return holder
    }

    /// The submenu opened: show what's known, and look for more.
    func weekMenuOpened() {
        weekUse.refresh(claudeSince: weekBegan(usageLimits, now: Date()), codexSince: weekBegan(codexLimits, now: Date())) { [weak self] in
            self?.fillWeekMenu()
        }
        fillWeekMenu()
    }

    private func fillWeekMenu() {
        guard let menu = weekMenu else { return }
        menu.removeAllItems()
        func note(_ s: String) { let n = NSMenuItem(title: s, action: nil, keyEquivalent: ""); n.isEnabled = false; menu.addItem(n) }
        guard let all = weekUse.rows else { note("Reading this week's sessions…"); return }
        if all.isEmpty { note(weekUse.reading ? "Reading this week's sessions…" : "Nothing used on this Mac this week"); return }
        let agents = [CodingAgent.claude, .codex].filter { a in all.contains { $0.agent == a } }
        for a in agents {
            if a != agents.first { menu.addItem(.separator()) }
            let rows = all.filter { $0.agent == a }
            note(agents.count > 1 ? "\(a.displayName), on this Mac" : "Share of this Mac's use")
            for r in rows.prefix(10) {
                let ago = sessionSpan(Date().timeIntervalSince(r.last))
                let it = item("\(r.percent)  \(r.name)", #selector(copyResumeCommand(_:)),
                              subtitle: (r.title != nil ? r.folder.map { "\($0), " } ?? "" : "") + "last used \(ago) ago",
                              tip: "Copy the command that reopens it")
                it.representedObject = r.resumeCommand
                menu.addItem(it)
            }
            let more = rows.dropFirst(10)
            if !more.isEmpty { note("\(more.count) more, \(Int((more.map(\.share).reduce(0, +) * 100).rounded()))% together") }
        }
        menu.addItem(.separator())
        note("Click one to copy the command that reopens it")
        if agents.contains(.claude) { note("An estimate: tokens weighed by their API price") }
    }

    @objc private func copyResumeCommand(_ sender: NSMenuItem) {
        guard let cmd = sender.representedObject as? String else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(cmd, forType: .string)
        logLine("copied the command that reopens a session")
        let c = UNMutableNotificationContent()
        c.title = "Copied"; c.body = "Paste it into a terminal to open the session again."
        UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: "ka_session", content: c, trigger: nil))
    }
}
