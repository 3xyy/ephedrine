import Cocoa
import EphedrineCore

// ── Going on after a usage limit resets (rules in core LimitStop.swift) ──
// Everything here runs on continueQueue unless it says otherwise.

/// One chat at a usage limit, from the notice on its screen or from its transcript.
struct LimitEpisode {
    var menuHandled = false     // answered (or deliberately skipped) Claude Code's limit menu
    var otherMenuNoted = false  // logged that another menu (not the limit one) was open
    var noted = false           // logged why we're not waiting
    var wait: LimitWait?        // set only for a reset within limitWaitCap
    var sid: String?            // its chat, when the hook noted where that runs
    var ended = false           // it went on, or was given up: kept while the notice shows, so that isn't taken for a new limit
    var waiting: LimitWait? { ended ? nil : wait }
}

/// A chat in a pane or tab, and what its transcript says about a limit.
struct LimitChat {
    let sid: String
    let known: Bool          // its transcript was found
    let stop: LimitStop?
}

/// Follows the transcripts of the chats in panes and tabs: the end of each once, then what's added.
final class LimitTranscripts {
    private var known: [String: LimitFollower] = [:]
    private var misses: [String: Date] = [:]

    func chat(_ sid: String) -> LimitChat {
        guard var f = known[sid] ?? find(sid).map({ LimitFollower(path: $0) }) else { return LimitChat(sid: sid, known: false, stop: nil) }
        let l = f.look()
        known[sid] = l.known ? f : nil
        return LimitChat(sid: sid, known: l.known, stop: l.stop)
    }

    func forget(but sids: Set<String>) { known = known.filter { sids.contains($0.key) }; misses = misses.filter { sids.contains($0.key) } }

    private func find(_ sid: String) -> String? {
        if let m = misses[sid], Date().timeIntervalSince(m) < 60 { return nil }
        let projects = "\(home)/.claude/projects"
        let path = ((try? fm.contentsOfDirectory(atPath: projects)) ?? []).lazy.map { "\(projects)/\($0)/\(sid).jsonl" }.first { fm.fileExists(atPath: $0) }
        misses[sid] = path == nil ? Date() : nil
        return path
    }
}

extension AppController {
    /// The Claude sessions that run in a pane or tab "continue" can be typed into: key → session, the newest one there.
    func paneSessions() -> [String: String] {
        let all = processSnapshot()
        var newest: [String: (sid: String, at: Date)] = [:]
        for (sid, p) in readPlaces() where agentForSession(sid) == .claude && placeAlive(p.place, noted: p.at, all) {
            guard let key = typingKey(p.place, cmuxPrefix: cmuxKeyPrefix)?.lowercased(), p.at > newest[key]?.at ?? .distantPast else { continue }
            newest[key] = (sid, p.at)
        }
        return newest.mapValues(\.sid)
    }

    /// The same with what each chat's transcript says about a limit.
    func limitChats() -> [String: LimitChat] {
        let sids = paneSessions()
        limitTranscripts.forget(but: Set(sids.values))
        return sids.mapValues { limitTranscripts.chat($0) }
    }

    /// A usage-limit notice is on this tab: answer Claude Code's menu with a
    /// "wait" option, then wait for the reset (only if it's within limitWaitCap).
    func handleUsageLimit(_ tab: ScanTab, now: Date, chats: [String: LimitChat], sessionReset: Date?) {
        let key = tab.key
        var ep = limitEpisodes[key] ?? LimitEpisode()
        defer { limitEpisodes[key] = ep }

        switch limitMenuStep(tab.text, handled: ep.menuHandled, otherNoted: ep.otherMenuNoted) {
        case .nothing: break
        case .noteOther:
            ep.otherMenuNoted = true
            let labels = menuOptions(tab.text).map { "\($0.number). \($0.label)" }.joined(separator: " | ")
            logLine("usage limit on \(key): a menu is open that isn't the limit menu, left it alone [\(labels)]")
        case .pick(let choice):
            ep.menuHandled = true   // one try per episode, never keep typing into a menu
            if cmuxScan.stuck.contains(key) {
                logLine("usage limit on \(key): not picking option \(choice.number), typing there changed nothing before")
            } else {
                switch sendToTab(choice.number, tab.source, trigger: .limitMenu(choice), canTypeNow: canTypeNow) {
                case .notAwake: ep.menuHandled = false   // nothing typed; try again once properly awake
                case .skipped(let why): logLine("usage limit on \(key): option \(choice.number) not picked, nothing was typed: \(why)")
                case .typed:
                    noteCmuxTyped(key, screen: tab.text)
                    logLine("usage limit on \(key): picked option \(choice.number), wait for the reset")
                }
            }
        }

        guard ep.wait == nil, !ep.noted else { return }
        // Something besides the limit text itself must say this is Claude Code,
        // so a pasted doc or log in a plain shell can't schedule a keystroke.
        guard ep.menuHandled || claudeAutoResumeVisible(tab.text) || claudeUIVisible(tab.text) else { return }
        let chat = chats[key.lowercased()]
        ep.sid = chat?.sid
        if let stop = chat?.stop {
            if let over = stop.over {   // an old notice, seen after a restart
                ep.noted = true
                logLine("usage limit on \(key): an old notice, \(over.rawValue)"); return
            }
            ep.wait = limitWaitFrom(stop, fallback: sessionReset, now: now)
        }
        playSound(.usage)   // once per limit: every way on from here closes this part of the episode
        if ep.wait == nil {
            guard let reset = parseResetTime(tab.text, now: now) else {
                ep.noted = true
                logLine("usage limit on \(key): no reset time on screen, not waiting"); return
            }
            guard reset.timeIntervalSince(now) <= limitWaitCap else {
                ep.noted = true
                logLine("usage limit on \(key): resets \(clockStr(reset)), too far off to keep the Mac awake for"); return
            }
            ep.wait = LimitWait(reset: reset)
        }
        if let w = ep.wait { logLimitWait(key, w) }
    }

    private func logLimitWait(_ key: String, _ w: LimitWait, _ from: String = "") {
        logLine("usage limit on \(key): resets \(clockStr(w.reset))\(from), "
                + (onACPower() ? "staying awake; "
                   : "on battery, so awake only for the last hour (asleep at the reset with the lid open, it's woken at its next nap); ")
                + "will type continue right after")
    }

    /// For one source's keys (`cmux` or Terminal's): finds chats that stand
    /// still without a notice on screen, types "continue" once a reset has
    /// passed, and checks that they went on.
    func resumeDueLimits(_ tabs: [ScanTab], now: Date, sourceRead: (String) -> Bool, cmux: Bool, flags: ScanFlags,
                         chats: [String: LimitChat]) {
        let byKey = Dictionary(tabs.map { ($0.key, $0) }, uniquingKeysWith: { a, _ in a })
        for tab in tabs {
            guard let chat = chats[tab.key.lowercased()], let stop = chat.stop, let w = limitWaitFrom(stop, fallback: flags.sessionReset, now: now) else { continue }
            if let ep = limitEpisodes[tab.key] {
                guard ep.ended || ep.wait == nil, w.reset > (ep.wait?.reset ?? .distantPast) + 60 else { continue }
            }
            var ep = LimitEpisode(); ep.wait = w; ep.sid = chat.sid
            ep.menuHandled = limitEpisodes[tab.key]?.menuHandled ?? false
            limitEpisodes[tab.key] = ep
            logLimitWait(tab.key, w, " (by its transcript)")
        }
        for key in Array(limitEpisodes.keys) where key.hasPrefix(cmuxKeyPrefix) == cmux {
            guard var ep = limitEpisodes[key] else { continue }
            let tab = byKey[key], showing = tab.map { usageLimitVisible($0.text) } ?? false
            guard !ep.ended, var w = ep.wait else {
                if !showing && sourceRead(key) { limitEpisodes[key] = nil }   // a failed read says nothing
                continue
            }
            let chat = chats[key.lowercased()], stop = chat?.stop
            var step: LimitStep
            if ep.sid != nil, chat?.sid != ep.sid {
                step = .over(chat == nil ? "the chat was closed" : "another chat runs there now")
            } else {
                // A cmux pane may show a part you scrolled to: sendToCmux looks at its real end.
                let free = tab.map { stop != nil && cmux ? true : limitPromptFree($0.text) } ?? false
                step = w.step(LimitLook(now: now, chatKnown: chat?.known ?? false, stop: stop, screenRead: tab != nil, noticeShowing: showing,
                                        claudeHoldsPrompt: tab.map { claudeHoldsPrompt($0.text) } ?? false, atPrompt: free,
                                        stuck: cmuxScan.stuck.contains(key), fullyAwake: flags.fullyAwake, wokenForIt: flags.wokeForLimit))
            }
            if step == .type, let tab {
                switch sendToTab("continue", tab.source, trigger: .limitReset(chatStopped: stop != nil), canTypeNow: canTypeNow) {
                case .notAwake: break   // nothing typed; try again once properly awake
                case .skipped(let why):
                    if w.why != why { logLine("usage limit on \(key): it reset, but nothing was typed yet: \(why)") }
                    w.notTyped(why)
                case .typed:
                    w.typed(at: now)
                    noteCmuxTyped(key, screen: tab.text)
                    logLine("usage limit on \(key): it reset → typed continue" + (w.tries > 1 ? " (try \(w.tries))" : ""))
                }
            }
            ep.wait = w
            switch step {
            case .wait, .type: break
            case .over(let why):
                ep.ended = true
                logLine("usage limit on \(key): over, \(why)")
            case .missed:
                ep.ended = true
                logLine("usage limit on \(key): it reset while the Mac was asleep, not typing")
                limitNotify("The usage limit reset while the Mac was asleep", "A chat still waits. Say “continue” there.", ep.sid)
            case .giveUp(let why):
                ep.ended = true
                logLine("usage limit on \(key): it reset, but the chat still waits: \(why)")
                limitNotify("A chat still waits after its limit reset", "“continue” couldn't be typed: \(why). Say it there yourself.", ep.sid)
            }
            limitEpisodes[key] = ep
        }
    }

    private func limitNotify(_ title: String, _ body: String, _ sid: String?) {
        DispatchQueue.main.async { [weak self] in
            self?.pauseNotify(title, body, sids: sid.map { [$0] } ?? [])
            self?.playSound(.attention)
        }
    }

    /// cmux can't be read. A wait whose chat is known goes on by its transcript; the rest is forgotten, and said so.
    func forgetCmuxLimits(keepKnown: Bool) {
        for (key, ep) in limitEpisodes where key.hasPrefix(cmuxKeyPrefix) && !(keepKnown && ep.sid != nil) {
            if ep.waiting != nil { logLine("usage limit on \(key): not waiting any more, cmux can't be read") }
            limitEpisodes[key] = nil
        }
    }

    /// Main thread: who goes on by itself, and when.
    func addLimitItem(to menu: NSMenu) {
        guard settings.autoResumeLimit, let text = limitWaitText(limitWaits.map { ($0.reset, $0.tries) }, now: Date(), clock: clockStr) else { return }
        let it = item(text.title, nil, subtitle: text.detail, symbol: "hourglass")
        it.isEnabled = false
        menu.addItem(it)
    }
}
