import Cocoa
import EphedrineCore
import UserNotifications

// Messages in the menu: the count, and what the page needs to know from the app.

func openBrowserPage(_ url: URL) { NSWorkspace.shared.open(url) }

extension AppController {
    @objc func openMessages() { messagesWindow.show(self) }
    /// A file from Messages, in its app or in the Finder. On main. nil: done, else why not.
    func openNamedFile(_ path: String, show: Bool) -> String? {
        let url = URL(fileURLWithPath: path)
        if show {
            guard (try? url.checkResourceIsReachable()) == true else { return FileProblem.gone.words }
            NSWorkspace.shared.activateFileViewerSelecting([url]); return nil
        }
        return NSWorkspace.shared.open(url) ? nil : "No app opened it."
    }
    func openMessagesInBrowser() {
        MessagesAPI.shared.controller = self
        MessagesServer.shared.openInBrowser { why in
            guard let why else { return }
            let a = NSAlert(); a.messageText = "Messages didn't open in your browser"; a.informativeText = why; a.runModal()
        }
    }

    /// The sessions that work or wait right now, for the page. On main.
    func tellMessagesWhoWorks() {
        let scan = readSessions()
        MessagesFeed.shared.sessionsNow(working: Set(scan.working), needs: Set(scan.openWaits.keys))
    }

    /// Every 20 seconds: the menu's count, or letting go of what isn't needed.
    func messagesTick() {
        let now = Date()
        guard now.timeIntervalSince(messagesTickAt) > 20 else { return }
        messagesTickAt = now
        tellMessagesWhoWorks()
        let count = settings.messagesCount, tell = settings.notifyNeedsYou
        MessagesFeed.shared.look(back: settings.messagesDays)
        MessagesFeed.shared.queue.async(qos: .utility) { [weak self] in
            let now = MessagesFeed.shared.rest(follow: count || tell)
            DispatchQueue.main.async {
                guard let self else { return }
                self.messagesLine = count ? now.line : nil
                if tell { self.tellOfCommands(now.handed, working: now.working, seen: now.seen) }
            }
        }
    }

    /// A message hands you a command, or a session stopped with an error: say so, once, and take it away again when it's done.
    private func tellOfCommands(_ handed: [CommandNotices.Handed], working: Set<String>, seen: Date) {
        let center = UNUserNotificationCenter.current()
        for n in commandNotices.due(handed, working: working, retrying: retryingSessions, gaveUp: gaveUpAt, seen: messagesWindow.isInFront ? Date() : seen, fullyAwake: fullyAwake, now: Date(), isOpen: isSessionOpen) {
            logLine("told you about session \(shortSessionID(n.session)): a command for you, or it stopped with an error")
            playSound(.needsYou)
            let c = UNMutableNotificationContent(); c.title = n.title; c.body = n.body
            c.userInfo = ["session": n.session, "message": n.message]
            center.add(UNNotificationRequest(identifier: "ka_command_\(n.session)", content: c, trigger: nil))
        }
        let over = commandNotices.over(handed)
        if !over.isEmpty { center.removeDeliveredNotifications(withIdentifiers: over.map { "ka_command_\($0)" }) }
    }

    /// By where it was at its last prompt, and what runs there now.
    func isSessionOpen(_ sid: String) -> Bool {
        readPlaces()[sid].map { placeAlive($0.place, noted: $0.at, processSnapshot()) } ?? false
    }

    func addMessagesItem(to menu: NSMenu) {
        menu.addItem(item("Messages…", #selector(openMessages), subtitle: messagesLine, tip: "Everything Claude said to you, in one window", symbol: "text.bubble"))
    }
}
