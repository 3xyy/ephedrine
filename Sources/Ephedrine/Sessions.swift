import Cocoa
import Darwin
import EphedrineCore
import UserNotifications

// The menu's Sessions list, and going to one. The rules are in Places.swift
// (EphedrineCore); this reads the files and brings the window to the front.

let placesDir = "\(home)/.claude/ephedrine/places"

/// Going to a session asks other programs, so never on the main thread.
private let goQueue = DispatchQueue(label: "ephedrine.goto", qos: .userInitiated)

/// The terminal a process belongs to ("/dev/ttys003"), from the kernel.
private func processTTY(_ pid: Int32) -> String? {
    var mib: [Int32] = [CTL_KERN, KERN_PROC, KERN_PROC_PID, pid]
    var k = kinfo_proc(), size = MemoryLayout<kinfo_proc>.stride
    guard sysctl(&mib, u_int(mib.count), &k, &size, nil, 0) == 0, size > 0, k.kp_eproc.e_tdev != -1,
          let name = devname(k.kp_eproc.e_tdev, S_IFCHR) else { return nil }
    let tty = "/dev/" + String(cString: name)
    return validTTY(tty) ? tty : nil
}

private func runningApp(_ bundleID: String?) -> NSRunningApplication? {
    guard let bundleID else { return nil }
    return NSRunningApplication.runningApplications(withBundleIdentifier: bundleID).first { !$0.isTerminated }
}

private func windowedApp(of pid: Int32) -> NSRunningApplication? {
    hostApp(of: pid, processSnapshot()) { NSRunningApplication(processIdentifier: $0)?.activationPolicy == .regular }
        .flatMap { NSRunningApplication(processIdentifier: $0) }
}

private func bringToFront(_ app: NSRunningApplication) {
    guard let url = app.bundleURL else { return }
    let c = NSWorkspace.OpenConfiguration()
    c.activates = true
    NSWorkspace.shared.openApplication(at: url, configuration: c)
}

/// Shows the session's tmux pane, and says which terminal shows tmux.
private func showTmuxPane(_ pane: String, socket: String?) -> (tty: String, pid: Int32)? {
    guard let tmux = tmuxPath() else { return nil }
    // Only a socket of yours: anything else there would be someone else's tmux.
    if let socket {
        var st = stat()
        guard lstat(socket, &st) == 0, st.st_mode & S_IFMT == S_IFSOCK, st.st_uid == getuid() else { return nil }
    }
    let on = socket.map { ["-S", $0] } ?? []
    guard runTmux(tmux, on + ["select-window", "-t", pane]).status == 0 else { return nil }
    _ = runTmux(tmux, on + ["select-pane", "-t", pane])
    let r = runTmux(tmux, on + ["list-clients", "-t", pane, "-F", "#{client_tty} #{client_pid}"])
    for line in r.out.split(separator: "\n") {
        let w = line.split(separator: " ").map(String.init)
        if w.count == 2, validTTY(w[0]), let pid = Int32(w[1]) { return (w[0], pid) }
    }
    return nil
}

/// Why a session's window didn't come up, and a command that would open it.
struct CantShow { let why: String; var command: String? = nil }

/// What Claude Code says about its running processes.
private func claudeProcesses(_ all: [ProcEntry]) -> [ClaudeProcess] {
    let dir = "\(home)/.claude/sessions"
    return ((try? fm.contentsOfDirectory(atPath: dir)) ?? []).filter { $0.hasSuffix(".json") }
        .compactMap { fm.contents(atPath: "\(dir)/\($0)").flatMap(parseClaudeProcess) }
        .filter { c in   // a file can outlive its process, and the number go to another
            all.contains { $0.pid == c.pid && Double($0.start) / 1_000_000 <= (c.started ?? .distantFuture).timeIntervalSince1970 + 2 }
        }
}

/// Where a process that left no note is, from its environment.
private func placeNow(_ pid: Int32, tty: String?) -> SessionPlace {
    SessionPlace(env: procArgs2(pid).flatMap(parseProcEnv) ?? [:], pid: pid, tty: tty)
}

/// Brings the session's window to the front. nil when it did, else why not.
private func show(_ sid: String, _ noted: SessionPlace) -> CantShow? {
    let all = processSnapshot()
    func commands() -> [(pid: Int32, argv: [String])] { all.compactMap { e in browserArgv(pid: e.pid).map { (pid: e.pid, argv: $0) } } }
    switch sessionWindow(sid, noted, agentForSession(sid) == .claude ? claudeProcesses(all) : [], running: commands) {
    case .own:
        return show(noted).map { CantShow(why: $0) }
    case .shownBy(let pid):
        return show(placeNow(pid, tty: processTTY(pid))).map { CantShow(why: $0) }
    case .hidden(let job):
        let why = "It's running in the background and no window shows it."
        guard let job else { return CantShow(why: why) }
        return CantShow(why: why + " Paste into a terminal to open it: claude attach \(job)", command: "claude attach \(job)")
    }
}

/// The cmux pane a session is really in, to type there: its process says it has this very
/// session on its screen. A place noted at an earlier prompt isn't enough: /clear, resume and
/// ← put another chat into the same pane.
func typingPane(_ sid: String, _ noted: SessionPlace) -> Result<String, CantType> {
    let all = processSnapshot(), procs = claudeProcesses(all)
    guard let own = procs.first(where: { $0.session == sid && $0.pid == noted.pid }) ?? procs.first(where: { $0.session == sid }) else { return .failure(CantType("That session isn't open any more.")) }
    guard !own.background, own.showing == nil else { return .failure(CantType("It runs in the background, so there's no prompt of its own to type into.")) }
    let place = own.pid == noted.pid ? noted : placeNow(own.pid, tty: processTTY(own.pid))
    guard place.tmuxPane == nil, let pane = cmuxPane(place, host: windowedApp(of: own.pid)?.bundleIdentifier, cmux: cmuxBundleID) else { return .failure(CantType("Ephedrine can only type into cmux.")) }
    return .success(pane)
}

/// Picks the pane in cmux. nil when it did, else why not.
private func showCmuxPane(_ surface: String, _ cli: String) -> String? {
    guard let password = CmuxKeychain.read().password else {
        return "cmux is in front, but Ephedrine needs its password to pick the pane (Settings, Connections)."
    }
    let list = runCmux(cli, cmuxListArgs, password: password)
    if cmuxAccess(exitCode: list.status, output: list.err + "\n" + list.out) == .denied { return cmuxDeniedText + "." }
    guard list.status == 0, !list.timedOut else { return "cmux didn't say where the pane is: \(cmuxWhy(list))" }
    guard let at = cmuxWhere(list.out, surface: surface) else { return "Its pane in cmux is closed." }
    for args in [["focus-window", "--window", at.window], ["select-workspace", "--workspace", at.workspace, "--window", at.window],
                 ["focus-panel", "--panel", surface, "--workspace", at.workspace, "--window", at.window]] {
        let r = runCmux(cli, args, password: password)
        if r.status != 0 || r.timedOut { return "cmux couldn't show the pane (\(args[0])): \(cmuxWhy(r))" }
    }
    return nil
}

/// The same for a place whose process is the one in the window.
private func show(_ noted: SessionPlace) -> String? {
    var p = noted
    if let pane = p.tmuxPane {
        guard let client = showTmuxPane(pane, socket: p.tmuxSocket) else { return "It runs in tmux, and no window shows that session right now." }
        // Inside tmux the environment is that of the window tmux was started in, not the one showing it.
        p = placeNow(client.pid, tty: client.tty)
    }
    let tty = p.tty ?? p.pid.flatMap(processTTY), host = p.pid.flatMap(windowedApp)
    if let surface = cmuxPane(p, host: host?.bundleIdentifier, cmux: cmuxBundleID), let cli = runningCmuxCLI(), let cmux = runningApp(cmuxBundleID) {
        let why = showCmuxPane(surface, cli)
        bringToFront(cmux)
        return why
    }
    guard let app = host ?? runningApp(p.app) else { return "Its window can't be found." }
    if let tty, let id = app.bundleIdentifier, let script = showTabScript(app: id, tty: tty) {
        let (out, err) = runOsascript(script)
        if out.trimmingCharacters(in: .whitespacesAndNewlines) == "ok" { return nil }
        logLine("go to session: \(id) didn't show the tab" + (err.isEmpty ? "" : ": \(err)"))
    }
    bringToFront(app)
    return nil
}

extension AppController {
    func readPlaces() -> [String: (place: SessionPlace, at: Date)] {
        var out: [String: (place: SessionPlace, at: Date)] = [:]
        for f in (try? fm.contentsOfDirectory(atPath: placesDir)) ?? [] where !f.hasPrefix(".") {
            let path = "\(placesDir)/\(f)"
            guard let text = try? String(contentsOfFile: path, encoding: .utf8),
                  let at = (try? fm.attributesOfItem(atPath: path))?[.modificationDate] as? Date else { continue }
            out[f] = (parsePlace(text), at)
        }
        return out
    }

    /// The open sessions, read when the menu opens or the shortcut is pressed.
    func sessionList() -> [SessionRow] {
        let scan = readSessions(), places = readPlaces(), all = processSnapshot()
        for (sid, p) in places where scan.live[sid] == nil && scan.waiting[sid] == nil && !placeAlive(p.place, noted: p.at, all) {
            try? fm.removeItem(atPath: "\(placesDir)/\(sid)")   // closed without saying so
        }
        var titles: [String: String] = [:]
        for sid in places.keys where agentForSession(sid) == .claude { titles[sid] = transcriptTitle(sid) }
        return sessionRows(scan, places: places, alive: { placeAlive($0, noted: $1, all) }, titles: titles)
    }

    /// The session's title, from the end of its transcript; read again only once that has grown.
    private func transcriptTitle(_ sid: String) -> String? {
        let projects = "\(home)/.claude/projects"
        var path = sessionTitles[sid]?.path
        if path == nil {
            let folders: [String] = (try? fm.contentsOfDirectory(atPath: projects)) ?? []
            path = folders.first { fm.fileExists(atPath: "\(projects)/\($0)/\(sid).jsonl") }.map { "\(projects)/\($0)/\(sid).jsonl" }
        }
        guard let path, let f = FileHandle(forReadingAtPath: path) else { return nil }
        defer { try? f.close() }
        let size = (try? f.seekToEnd()) ?? 0
        if let known = sessionTitles[sid], known.size == size { return known.title }
        try? f.seek(toOffset: size > 1 << 20 ? size - 1 << 20 : 0)
        let tail = String(decoding: (try? f.readToEnd()) ?? Data(), as: UTF8.self)
        let title = sessionTitle(transcriptTail: tail) ?? sessionTitles[sid]?.title
        sessionTitles[sid] = (path, size, title)
        return title
    }

    /// The sessions that need you, right under the status card, then all of them in a submenu.
    func addSessionItems(to menu: NSMenu) {
        let rows = sessionList()
        guard !rows.isEmpty else { return }
        for r in rows.filter({ $0.state == .needsYou && $0.canGo }).prefix(3) {
            menu.addItem(sessionItem(r, title: "Go to \(r.name)"))
        }
        let sub = NSMenu()
        sub.autoenablesItems = false
        for r in rows.prefix(15) { sub.addItem(sessionItem(r, title: r.name)) }
        if rows.count > 15 {
            let more = NSMenuItem(title: "\(rows.count - 15) more", action: nil, keyEquivalent: "")
            more.isEnabled = false
            sub.addItem(more)
        }
        let holder = NSMenuItem(title: "Sessions", action: nil, keyEquivalent: "")
        holder.image = NSImage(systemSymbolName: "list.bullet", accessibilityDescription: nil)
        holder.subtitle = sessionsSummary(rows)
        holder.submenu = sub
        menu.addItem(holder)
    }

    private func sessionItem(_ r: SessionRow, title: String) -> NSMenuItem {
        let symbol: String
        switch r.state { case .needsYou: symbol = "exclamationmark.bubble"; case .working: symbol = "ellipsis.circle"; case .done: symbol = "checkmark.circle" }
        let it = item(title, #selector(sessionChosen(_:)), subtitle: r.detail(now: Date()),
                      tip: r.canGo ? "Go to its window" : "Ephedrine learns where it runs at its next prompt.", symbol: symbol)
        it.representedObject = r.session
        it.isEnabled = r.canGo
        return it
    }

    @objc private func sessionChosen(_ sender: NSMenuItem) {
        if let sid = sender.representedObject as? String { goToSession(sid) }
    }

    /// Whether a notification about this session can offer to go there.
    func canGoToSession(_ sid: String) -> Bool { fm.fileExists(atPath: "\(placesDir)/\(sid)") }

    /// `told`: gets the reason it couldn't, or nil, in place of a notification.
    func goToSession(_ sid: String, told: ((String?) -> Void)? = nil) {
        guard let place = readPlaces()[sid]?.place else {
            let why = "Ephedrine learns where it runs at its next prompt."
            if let told { told(why) } else { cantGo(why) }
            return
        }
        lastVisited = sid
        let name = "\(agentForSession(sid).displayName) \(shortSessionID(sid))"
        goQueue.async { [weak self] in
            let problem = show(sid, place)
            logLine("go to session: \(name), " + (problem == nil ? "showed it" : "couldn't"))
            guard let problem else { told?(nil); return }
            DispatchQueue.main.async {
                if let c = problem.command {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(c, forType: .string)
                }
                let why = problem.why + (problem.command == nil ? "" : " (copied)")
                if let told { told(why) } else { self?.cantGo(why) }
            }
        }
    }

    /// The shortcut: the one that needs you, else the one that finished last.
    func goToNextSession() {
        guard let next = nextToVisit(sessionList(), last: lastVisited) else {
            sessionNotify("No agent needs you", "Nothing is waiting for you, and no finished session is open.")
            return
        }
        goToSession(next.session)
    }

    private func cantGo(_ why: String) {
        logLine("go to session: \(why)")
        sessionNotify("Can't go to that session", why)
    }

    private func sessionNotify(_ title: String, _ body: String) {
        let c = UNMutableNotificationContent(); c.title = title; c.body = body
        UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: "ka_session", content: c, trigger: nil))
    }
}
