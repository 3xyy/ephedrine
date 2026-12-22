import Cocoa
import EphedrineCore

// The menu's "Stop caffeinate": see Caffeinate.swift in EphedrineCore for which
// ones count. Looked for when the menu opens, never on a timer.

extension AppController {
    private func strays() -> [ProcEntry] { forgottenCaffeinates(processSnapshot(), now: Date(), argv: browserArgv(pid:)) }

    func addCaffeinateItem(to menu: NSMenu) {
        let found = strays()
        guard let oldest = found.first else { return }
        let since = Date().timeIntervalSince1970 - Double(oldest.start) / 1_000_000
        menu.addItem(item("Stop caffeinate", #selector(stopCaffeinate),
                          subtitle: "Keeping the Mac awake for \(sessionSpan(since))" + (found.count > 1 ? ", and \(found.count - 1) more" : ""),
                          tip: "Started outside Ephedrine, with nothing that ends it. Until it's stopped, macOS won't sleep by itself.",
                          symbol: "cup.and.saucer.fill"))
    }

    @objc private func stopCaffeinate() {
        for p in strays() {   // looked up again: the menu can stay open for a while
            let ok = kill(p.pid, SIGTERM) == 0
            logLine("stopped a caffeinate started outside Ephedrine (pid \(p.pid))" + (ok ? "" : ": failed, \(String(cString: strerror(errno)))"))
        }
    }
}
