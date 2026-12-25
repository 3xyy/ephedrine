import Cocoa
import EphedrineCore

// Replies and answers from the Messages page, typed into the session's cmux pane.
// What is typed is decided in core (Reply.swift, QuestionCard.swift). Runs on
// continueQueue, so two things are never typed at the same time. Words of a
// reply never go into the log.

extension AppController {
    /// Whether to offer it; `typingPane` proves it when something is sent.
    func canTypeInto(_ sid: String) -> Bool {
        guard let p = (try? String(contentsOfFile: "\(placesDir)/\(sid)", encoding: .utf8)).map(parsePlace) else { return false }
        return p.cmuxSurface != nil && p.tmuxPane == nil && p.job == nil
    }

    /// `transcript`: the session's file, where a reply shows up once Claude has it.
    func sendReply(_ text: String, to sid: String, transcript: String, done: @escaping (Sent) -> Void) {
        continueQueue.async { [self] in
            let s = typeReply(text, sid, transcript)
            logLine("messages: a reply to \(shortSessionID(sid)): \(s.state.rawValue)" + (s.why.isEmpty ? "" : " (\(s.why))"))
            done(s)
        }
    }

    /// Runs a command the way "!" does: its output lands in the chat. Doesn't wait for it to end.
    func runInSession(_ command: String, _ sid: String, transcript: String, done: @escaping (Sent) -> Void) {
        continueQueue.async { [self] in
            let s = typeCommand(command, sid, transcript)
            logLine("messages: a command in \(shortSessionID(sid)): \(s.state.rawValue)" + (s.why.isEmpty ? "" : " (\(s.why))"))
            done(s)
        }
    }

    /// `answered`: whether the transcript has the answer.
    func sendAnswers(_ answers: [CardAnswer], to questions: [ChatQuestion], in sid: String, answered: @escaping () -> Bool, done: @escaping (Sent) -> Void) {
        continueQueue.async { [self] in
            let s = answerCard(answers, questions, sid, answered)
            logLine("messages: an answer to \(shortSessionID(sid)): \(s.state.rawValue)" + (s.why.isEmpty ? "" : " (\(s.why))"))
            done(s)
        }
    }

    /// What the session offers for the plan it shows: Claude Code's own words, they differ with the version and the mode.
    func planOptions(_ file: String, in sid: String, done: @escaping (Result<[String], CantType>) -> Void) {
        continueQueue.async { [self] in
            let p: Pane
            switch pane(sid) { case .failure(let e): done(.failure(e)); return; case .success(let x): p = x }
            let r = runCmux(p.cli, cmuxLiveTailArgs(p.id), password: p.password)
            guard !r.timedOut, r.status == 0 else { done(.failure(CantType("The session's screen couldn't be read: \(cmuxWhy(r))."))); return }
            if case .stop(let why) = planStep(r.out, file: file, home: home, .back) { done(.failure(CantType(why))); return }
            done(.success(PlanScreen(r.out)?.options ?? []))
        }
    }

    /// `decided`: whether the transcript says so.
    func decidePlan(_ a: PlanAnswer, _ file: String, in sid: String, decided: @escaping () -> Bool, done: @escaping (Sent) -> Void) {
        continueQueue.async { [self] in
            let s = pressPlan(a, file, sid, decided)
            logLine("messages: a plan of \(shortSessionID(sid)) \(a == .back ? "sent back" : "approved"): \(s.state.rawValue)" + (s.why.isEmpty ? "" : " (\(s.why))"))
            done(s)
        }
    }

    private struct Pane { let id: String, cli: String, password: String }

    private func pane(_ sid: String) -> Result<Pane, CantType> {
        guard canTypeNow() else { return .failure(CantType("The Mac only just woke up. Try again in a moment.")) }
        guard let place = readPlaces()[sid]?.place else { return .failure(CantType("Ephedrine learns where it runs at its next prompt.")) }
        guard let cli = runningCmuxCLI() else { return .failure(CantType("Ephedrine can only type into cmux, and it isn't running.")) }
        guard let pw = CmuxKeychain.read().password else { return .failure(CantType("Ephedrine needs cmux's password to type there (Settings, Connections).")) }
        return typingPane(sid, place).map { Pane(id: $0, cli: cli, password: pw) }
    }

    private func typeReply(_ text: String, _ sid: String, _ transcript: String) -> Sent {
        let steps: [TypeStep]
        switch replyPlan(text) { case .refused(let why): return Sent(state: .not, why: why); case .steps(let s): steps = s }
        let p: Pane
        switch pane(sid) { case .failure(let e): return Sent(state: .not, why: e.why); case .success(let x): p = x }
        func now() -> CmuxInputState? { cmuxInputState(cli: p.cli, password: p.password, surfaceID: p.id) }
        let first = now()
        guard let first, first.terminal, first.agent else { return Sent(state: .not, why: "No Claude Code prompt is on its screen.") }
        switch first.prompt {
        case .empty: break
        case .draft: return Sent(state: .not, why: "Something is typed in its prompt already. Send or clear that first.")
        case .dialog: return Sent(state: .not, why: "It's asking something, so there's no prompt to type into.")
        case .unknown: return Sent(state: .not, why: "No Claude Code prompt is on its screen.")
        }
        let from = fileSize(transcript)
        let stuck = "Part of it is in the session's prompt and wasn't sent. Look there."
        for (n, s) in steps.enumerated() {
            let r: CmuxRun
            // A question can come up in between, and it would take these letters for its answer.
            if n > 0, let st = now(), st.prompt == .dialog { return Sent(state: .half, why: "A question came up while it was being typed. " + stuck) }
            switch s {
            case .text(let t): r = runCmux(p.cli, cmuxSendArgs(p.id, t, force: n > 0), password: p.password)
            case .newline: r = runCmux(p.cli, cmuxNewlineArgs(p.id), password: p.password)
            case .paste(let t): r = runCmux(p.cli, cmuxPasteArgs(p.id), password: p.password, input: Data(t.utf8), timeout: 15)
            }
            // A first try that timed out may still have typed something.
            guard !r.timedOut, r.status == 0 else { return n == 0 && !r.timedOut ? Sent(state: .not, why: cmuxWhy(r)) : Sent(state: .half, why: stuck + " (\(cmuxWhy(r)))") }
        }
        // It's all in the prompt, and it's still that session's.
        var there = false
        for _ in 0..<12 { if let st = now() { if st.prompt == .draft { there = true; break }; if st.prompt == .dialog { break } }; usleep(100_000) }
        guard there else { return Sent(state: .half, why: stuck) }
        guard case .success(let again) = pane(sid), again.id == p.id else { return Sent(state: .half, why: "The session changed while it was being typed. " + stuck) }
        let enter = runCmux(p.cli, cmuxEnterArgs(p.id, force: false), password: p.password)
        guard !enter.timedOut, enter.status == 0 else { return Sent(state: .half, why: "It's in the session's prompt, but Enter didn't work. Press it there. (\(cmuxWhy(enter)))") }
        // Sent is what the transcript has.
        let until = Date().addingTimeInterval(10)
        while Date() < until {
            if let seen = replySeen(in: read(transcript, from: from), text: text) { return Sent(state: seen == .taken ? .taken : .queued) }
            usleep(250_000)
        }
        return Sent(state: .unsure, why: "It was typed, but the chat doesn't have it yet. Look there before you send it again.")
    }

    private func typeCommand(_ command: String, _ sid: String, _ transcript: String) -> Sent {
        if let why = whyNotRun(command) { return Sent(state: .not, why: why) }
        let p: Pane
        switch pane(sid) { case .failure(let e): return Sent(state: .not, why: e.why); case .success(let x): p = x }
        func now() -> CmuxInputState? { cmuxInputState(cli: p.cli, password: p.password, surfaceID: p.id) }
        func screen() -> String? { let r = runCmux(p.cli, cmuxLiveTailArgs(p.id), password: p.password); return r.status == 0 && !r.timedOut ? r.out : nil }
        func shows(_ tries: Int, _ ok: (String) -> Bool) -> Bool {
            for n in 0..<tries { if n > 0 { usleep(100_000) }; if let s = screen(), ok(s) { return true } }
            return false
        }
        guard let first = now(), first.terminal, first.agent, first.prompt != .unknown else { return Sent(state: .not, why: "No Claude Code prompt is on its screen.") }
        if first.prompt == .draft { return Sent(state: .not, why: "Something is typed in its prompt already. Send or clear that first.") }
        if first.prompt == .dialog { return Sent(state: .not, why: "It's asking something, so there's no prompt to type into.") }
        let asked = "A question came up while the command was being typed. It wasn't run. Look in the session."
        /// Half a command is never left behind: one Enter would run it. Ctrl-U empties a line, Backspace goes to the one
        /// before it and at last out of shell mode. (Ctrl-C would stop Claude, and Esc does nothing there.)
        func undone(_ why: String) -> Sent {
            for _ in 0..<40 {
                if now()?.prompt == .dialog { return Sent(state: .half, why: asked) }
                if let s = screen(), shellPrompt(s) == nil, now()?.prompt == .empty { return Sent(state: .not, why: why + " Nothing was run.") }
                for k in ["ctrl+u", "backspace"] { _ = runCmux(p.cli, cmuxKeyArgs(p.id, k), password: p.password) }
            }
            return Sent(state: .half, why: why + " Part of the command is still in the session's prompt. Clear it there.")
        }
        let mark = runCmux(p.cli, cmuxSendArgs(p.id, "!", force: false), password: p.password)
        guard !mark.timedOut, mark.status == 0 else { return mark.timedOut ? undone("cmux: \(cmuxWhy(mark)).") : Sent(state: .not, why: "cmux: \(cmuxWhy(mark)).") }
        guard shows(15, { shellPrompt($0) != nil }) else { return undone("The prompt didn't go into shell mode.") }
        for s in runSteps(command) {
            var r: CmuxRun
            switch s {
            case .text(let t), .paste(let t):
                // A question that comes up in between would take these letters for its answer, so cmux is asked first. It also
                // says no to a prompt that holds something, and that's the "!" and the first lines.
                r = runCmux(p.cli, cmuxSendArgs(p.id, t, force: false), password: p.password)
                if !r.timedOut, r.status != 0, now()?.prompt != .dialog { r = runCmux(p.cli, cmuxSendArgs(p.id, t, force: true), password: p.password) }
            case .newline: r = runCmux(p.cli, cmuxNewlineArgs(p.id), password: p.password)
            }
            guard !r.timedOut, r.status == 0 else { return undone("cmux: \(cmuxWhy(r)).") }
        }
        // It's still that session's prompt, and it's all there, as it stands in the message.
        guard case .success(let again) = pane(sid), again.id == p.id else { return undone("The session changed while it was being typed.") }
        guard shows(15, { promptShows(command, $0) }) else { return undone("The prompt didn't show the whole command.") }
        let from = fileSize(transcript)
        // Never forced: a question that came up right now would take Enter for a yes, and cmux doesn't press it there.
        let enter = runCmux(p.cli, cmuxEnterArgs(p.id, force: false), password: p.password)
        if !enter.timedOut, enter.status != 0, now()?.prompt == .dialog { return Sent(state: .half, why: asked) }
        guard !enter.timedOut, enter.status == 0 else { return Sent(state: .half, why: "The command is in the session's prompt, but Enter didn't work. Press it there. (\(cmuxWhy(enter)))") }
        // The chat gets the command only once it has ended. Until then, a prompt that let go of it means it runs.
        let until = Date().addingTimeInterval(10)
        while Date() < until {
            if let seen = commandSeen(in: read(transcript, from: from), command) { return Sent(state: seen == .taken ? .taken : .queued) }
            if !first.working, let s = screen(), shellPrompt(s) == nil, now()?.prompt == .empty { return Sent(state: .taken) }
            usleep(200_000)
        }
        return Sent(state: .unsure, why: "It was typed, but the chat doesn't have it yet. Look there before you run it again.")
    }

    private func answerCard(_ answers: [CardAnswer], _ questions: [ChatQuestion], _ sid: String, _ answered: () -> Bool) -> Sent {
        let p: Pane
        switch pane(sid) { case .failure(let e): return Sent(state: .not, why: e.why); case .success(let x): p = x }
        let until = Date().addingTimeInterval(40)
        var pressed = 0, misses = 0, last: CardScreen?
        func ended(_ why: String) -> Sent { Sent(state: pressed == 0 ? .not : .half, why: pressed == 0 ? why : why + " Part of the answer is chosen there. Finish it in the session.") }
        reading: while Date() < until {
            let r = runCmux(p.cli, cmuxLiveTailArgs(p.id), password: p.password)
            guard !r.timedOut, r.status == 0 else { return ended("The session's screen couldn't be read: \(cmuxWhy(r)).") }
            // The card is as it was before the last key: look again, never press twice.
            let card = CardScreen(r.out)
            if pressed > 0, let card, card == last {
                guard misses < 15 else { return ended("The session didn't react.") }
                misses += 1; usleep(100_000); continue
            }
            misses = 0
            let args: [[String]]
            switch cardStep(r.out, questions, answers) {
            case .gone:
                if pressed == 0 { return Sent(state: .not, why: "That question isn't on the session's screen any more.") }
                for _ in 0..<32 {
                    if answered() { return Sent(state: .taken) }
                    usleep(250_000)
                    // The next question of the same card comes up a moment after the last one.
                    let again = runCmux(p.cli, cmuxLiveTailArgs(p.id), password: p.password)
                    if again.status == 0, let c = CardScreen(again.out), c != last { continue reading }
                }
                return Sent(state: .unsure, why: "It was answered there, but the chat doesn't have it yet.")
            case .stop(let why): return ended(why)
            case .press(let n): args = [cmuxSendArgs(p.id, n, force: true)]
            case .type(let words): args = typedPieces(words).map { cmuxSendArgs(p.id, $0, force: true) }
            case .down: args = [cmuxKeyArgs(p.id, "down")]
            case .enter: args = [cmuxKeyArgs(p.id, "enter")]
            }
            last = card
            for a in args {
                let r = runCmux(p.cli, a, password: p.password)
                pressed += 1
                guard !r.timedOut, r.status == 0 else { return ended("cmux: \(cmuxWhy(r)).") }
            }
        }
        return ended("It took too long.")
    }

    private func pressPlan(_ a: PlanAnswer, _ file: String, _ sid: String, _ decided: () -> Bool) -> Sent {
        let p: Pane
        switch pane(sid) { case .failure(let e): return Sent(state: .not, why: e.why); case .success(let x): p = x }
        for _ in 0..<6 {
            let r = runCmux(p.cli, cmuxLiveTailArgs(p.id), password: p.password)
            guard !r.timedOut, r.status == 0 else { return Sent(state: .not, why: "The session's screen couldn't be read: \(cmuxWhy(r)).") }
            let key: [String]
            switch planStep(r.out, file: file, home: home, a) {
            case .stop(let why): return Sent(state: .not, why: why)
            case .up: _ = runCmux(p.cli, cmuxKeyArgs(p.id, "up"), password: p.password); usleep(150_000); continue
            case .press(let n): key = cmuxSendArgs(p.id, n, force: true)
            case .escape: key = cmuxKeyArgs(p.id, "escape")
            }
            // Pressed once, whatever comes of it: the next thing on the screen may ask something else.
            let k = runCmux(p.cli, key, password: p.password)
            guard !k.timedOut, k.status == 0 else { return Sent(state: k.timedOut ? .unsure : .not, why: "cmux: \(cmuxWhy(k)).") }
            let until = Date().addingTimeInterval(10)
            while Date() < until {
                if decided() {
                    // Its prompt comes back a moment later, and your words go there.
                    if a == .back { for _ in 0..<30 { if cmuxInputState(cli: p.cli, password: p.password, surfaceID: p.id)?.prompt == .empty { break }; usleep(100_000) } }
                    return Sent(state: .taken)
                }
                usleep(250_000)
            }
            return Sent(state: .unsure, why: "It was chosen there, but the chat doesn't have it yet. Look in the session.")
        }
        return Sent(state: .not, why: "The session didn't react.")
    }

    private func fileSize(_ path: String) -> UInt64 { ((try? fm.attributesOfItem(atPath: path))?[.size] as? NSNumber)?.uint64Value ?? 0 }
    private func read(_ path: String, from: UInt64) -> Data {
        guard let f = FileHandle(forReadingAtPath: path) else { return Data() }
        defer { try? f.close() }
        try? f.seek(toOffset: from)
        return (try? f.read(upToCount: 32 << 20)) ?? Data()
    }
}
