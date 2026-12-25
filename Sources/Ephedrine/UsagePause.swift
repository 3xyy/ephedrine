import Cocoa
import EphedrineCore
import UserNotifications

// ── Pausing the agents at a level of a usage limit (rules in core UsagePause.swift) ──

private let pauseDir = "\(home)/.claude/ephedrine/pause"
private let stoppedDir = "\(pauseDir)/stopped"

/// A session to type "continue" into.
struct PausedSession: Equatable {
    let sid: String
    let key: String      // the scan's key for its pane or tab
    let due: Date
    let asked: Bool      // the owner said so just now: never too late
}

extension AppController {
    var usagePauseOn: Bool { settings.pauseAtSession > 0 || settings.pauseAtWeek > 0 }

    private static let pausable: [CodingAgent] = [.claude, .codex]

    /// The sessions the hook stopped, that are still open.
    func stoppedSessions(_ agent: CodingAgent) -> [String] { stoppedNow.filter { agentForSession($0) == agent } }

    private func readStopped() -> [String] {
        let names = ((try? fm.contentsOfDirectory(atPath: stoppedDir)) ?? []).filter { !$0.hasPrefix(".") }
        guard !names.isEmpty else { return [] }
        let places = readPlaces(), all = processSnapshot()
        return names.filter { sid in
            if let p = places[sid], placeAlive(p.place, noted: p.at, all) { return true }
            // Closed without saying so, or it ran without a window (claude -p).
            try? fm.removeItem(atPath: "\(stoppedDir)/\(sid)")
            return false
        }.sorted()
    }

    private func typable(_ sids: [String]) -> [(sid: String, key: String)] {
        let places = readPlaces()
        return sids.compactMap { sid in
            guard agentForSession(sid) == .claude, let p = places[sid]?.place, let k = typingKey(p, cmuxPrefix: cmuxKeyPrefix) else { return nil }
            return (sid, k)
        }
    }

    /// Call every tick, before what keeps the Mac awake is decided.
    func stepUsagePause() {
        let now = Date()
        stoppedNow = readStopped()
        for agent in Self.pausable {
            let shown = agent == .claude || settings.codexUsage   // Codex's limits aren't read with that off
            let before = usagePauses[agent.rawValue] ?? UsagePause()
            var p = before
            let event = p.step(agent == .claude ? usageLimits : codexLimits, sessionAt: shown ? settings.pauseAtSession : 0,
                               weekAt: shown ? settings.pauseAtWeek : 0, now: now)
            if p != before { usagePauses[agent.rawValue] = p }
            writePauseFile(agent, p, changed: p.main != before.main, now: now)
            switch event {
            case .paused(let r)?: notePaused(agent, r)
            case .lifted(let r, let byReset)?:
                let sids = stoppedSessions(agent)
                logLine("usage pause: over for \(agent.displayName) (\(byReset ? "the \(r.window.name) reset" : "its level was changed")), \(sids.count) stopped session(s)")
                if continuesByItself(r, byReset: byReset) {
                    goOn(agent, due: byReset ? (r.resetsAt ?? now) + UsagePause.afterReset : now, asked: !byReset)
                } else if !sids.isEmpty {
                    pauseNotify("The weekly limit has reset", waitingText(sids), sids: sids)
                }
            case nil: break
            }
        }
        giveUpOnLate(now)
        // Awake for the reset, as for a usage-limit wait: only for a session "continue" can be typed into.
        var at = toContinue.map(\.due)
        if let r = usagePauses[CodingAgent.claude.rawValue]?.main, r.window == .session, let reset = r.resetsAt,
           !typable(stoppedSessions(.claude)).isEmpty { at.append(reset + UsagePause.afterReset) }
        pauseResumeAts = at
    }

    /// The file the hook reads; gone when nothing is paused.
    private func writePauseFile(_ agent: CodingAgent, _ p: UsagePause, changed: Bool, now: Date) {
        let path = "\(pauseDir)/\(agent.rawValue)"
        guard let r = p.main, let since = p.since else {
            if pauseWritten.removeValue(forKey: agent.rawValue) != nil || changed || fm.fileExists(atPath: path) { try? fm.removeItem(atPath: path) }
            return
        }
        guard changed || usagePauseRenewDue(written: pauseWritten[agent.rawValue], now: now) else { return }
        try? fm.createDirectory(atPath: pauseDir, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        do {
            try usagePauseFile(since: since, note: usagePauseNote(r, agent: agent), now: now).write(toFile: path, atomically: true, encoding: .utf8)
            pauseWritten[agent.rawValue] = now
        } catch { logLine("usage pause: couldn't write \(path): \(error.localizedDescription)") }
    }

    /// Quitting: nobody is stopped any more. Who was stays noted for the next launch.
    func removePauseFiles() {
        for agent in Self.pausable { try? fm.removeItem(atPath: "\(pauseDir)/\(agent.rawValue)") }
        pauseWritten = [:]
    }

    private func notePaused(_ agent: CodingAgent, _ r: UsagePauseReason) {
        let reset = r.resetsAt.map { " It resets \(clockStr($0))." } ?? ""
        logLine("usage pause: \(agent.displayName) at \(r.percent)% of the \(r.window.name), its sessions stop at their next step.\(reset)")
        pauseNotify("\(agent.displayName) paused at \(r.percent)%", "Its sessions stop at their next step to save the rest of the \(r.window.name).\(reset) "
                    + (agent == .claude && r.window == .session ? "They go on after that. " : "") + "To go on now, use Ephedrine's menu.", sids: [])
        playSound(.usage)
    }

    private func waitingText(_ sids: [String]) -> String {
        sids.count == 1 ? "A paused \(agentForSession(sids[0]).displayName) session is waiting for you. Say “continue” there."
            : "\(sids.count) paused sessions are waiting for you. Say “continue” in each."
    }

    /// One waiting session: a click goes there.
    func pauseNotify(_ title: String, _ body: String, sids: [String]) {
        let c = UNMutableNotificationContent(); c.title = title; c.body = body
        let id = sids.count == 1 && canGoToSession(sids[0]) ? "ka_wait_\(sids[0])" : "ka_usagepause"
        UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: id, content: c, trigger: nil))
    }

    // MARK: going on

    /// Types "continue" into the agent's stopped sessions once `due`; says which it can't reach.
    private func goOn(_ agent: CodingAgent, due: Date, asked: Bool) {
        let sids = stoppedSessions(agent), can = typable(sids)
        toContinue.removeAll { agentForSession($0.sid) == agent }
        toContinue += can.map { PausedSession(sid: $0.sid, key: $0.key, due: due, asked: asked) }
        let rest = sids.filter { sid in !can.contains { $0.sid == sid } }
        if !rest.isEmpty { pauseNotify(asked ? "Some sessions need you" : "The limit has reset", waitingText(rest), sids: rest) }
    }

    /// Runs on continueQueue, once the Mac is awake enough to type.
    func continuePaused(_ tabs: [ScanTab], flags: ScanFlags, now: Date) {
        for s in flags.toContinue where now >= s.due {
            guard let tab = tabs.first(where: { $0.key.caseInsensitiveCompare(s.key) == .orderedSame }) else { continue }
            let step = limitResumeStep(sinceDue: s.asked ? 0 : now.timeIntervalSince(s.due), fullyAwake: flags.fullyAwake, wokenForIt: flags.wokeForLimit,
                                       atPlainPrompt: usagePauseAtPrompt(tab.text))
            var why: String?
            switch step {
            case .wait, .notAtPrompt: continue   // giveUpOnLate ends it
            case .missed: why = "the reset passed while the Mac was asleep"
            case .type:
                switch sendToTab("continue", tab.source, trigger: .usagePauseOver, canTypeNow: canTypeNow) {
                case .notAwake: continue
                case .skipped(let reason): why = reason
                case .typed: noteCmuxTyped(tab.key, screen: tab.text)
                }
            }
            logLine("usage pause: \(tab.key) " + (why.map { "not typing: \($0)" } ?? "typed continue"))
            DispatchQueue.main.async { [weak self] in self?.continued(s, problem: why != nil) }
        }
    }

    private func continued(_ s: PausedSession, problem: Bool) {
        toContinue.removeAll { $0 == s }
        if problem { pauseNotify("A paused session needs you", waitingText([s.sid]), sids: [s.sid]) }
        else {
            try? fm.removeItem(atPath: "\(stoppedDir)/\(s.sid)")
            stoppedNow.removeAll { $0 == s.sid }   // or the menu offers it again until the next tick
        }
    }

    /// Sessions whose screen couldn't be read, or wasn't at an empty prompt, for two minutes awake.
    private func giveUpOnLate(_ now: Date) {
        let late = toContinue.filter { s in
            !stoppedNow.contains(s.sid)   // the owner went on there, or closed it
                || (fullyAwake && now.timeIntervalSince(max(s.due, lastFullWake)) > 120)
        }
        guard !late.isEmpty else { return }
        toContinue.removeAll { late.contains($0) }
        let waiting = late.map(\.sid).filter { stoppedNow.contains($0) }
        guard !waiting.isEmpty else { return }
        logLine("usage pause: \(waiting.count) session(s) weren't at an empty prompt or couldn't be read, not typing")
        pauseNotify("Paused sessions need you", waitingText(waiting), sids: waiting)
    }

    // MARK: menu

    func addPauseItems(to menu: NSMenu) {
        for agent in Self.pausable {
            let sids = stoppedSessions(agent)
            if let r = usagePauses[agent.rawValue]?.main {
                let it = item("Let \(agent.displayName) go on anyway", #selector(goOnAnyway(_:)),
                              subtitle: "Paused at \(r.percent)% of the \(r.window.name)" + (r.resetsAt.map { ", resets \(clockStr($0))" } ?? ""),
                              tip: "It doesn't pause at this limit again until it has reset.", symbol: "play.circle")
                it.representedObject = agent.rawValue
                menu.addItem(it)
            } else if agent == .claude, toContinue.isEmpty {
                let n = typable(sids).count
                guard n > 0 else { continue }
                menu.addItem(item(n == 1 ? "Continue the paused session" : "Continue \(n) paused sessions", #selector(continueStopped),
                                  subtitle: "Paused at a usage limit", tip: "Types “continue” in each.", symbol: "play.circle"))
            }
        }
    }

    @objc private func goOnAnyway(_ sender: NSMenuItem) {
        guard let agent = (sender.representedObject as? String).flatMap(CodingAgent.init(rawValue:)) else { return }
        logLine("usage pause: \(agent.displayName) goes on anyway (menu)")
        usagePauses[agent.rawValue]?.waive()
        try? fm.removeItem(atPath: "\(pauseDir)/\(agent.rawValue)")   // before anything is typed
        pauseWritten[agent.rawValue] = nil
        goOn(agent, due: Date(), asked: true)
        evaluate()
    }

    @objc private func continueStopped() {
        logLine("usage pause: continuing the stopped sessions (menu)")
        goOn(.claude, due: Date(), asked: true)
        evaluate()
    }
}
