import Cocoa
import EphedrineCore
import Network
import Security

// The Messages page in your browser. Listens on 127.0.0.1 only, from "Open in
// browser" until Ephedrine quits, you turn it off, or nothing asked for 12
// hours. Who gets in is decided in core (LocalHTTP.swift).

final class MessagesServer {
    static let shared = MessagesServer()
    private let queue = DispatchQueue(label: "ephedrine.messages.server")
    private var listener: NWListener?          // on `queue`, as everything here
    private var door: LocalDoor?
    private var open: [ObjectIdentifier: NWConnection] = [:]
    private var page = PageUse()
    private(set) var refused = 0               // questions that didn't come from the page, since it was opened
    private var waiting: [(String?) -> Void] = []
    private(set) var isOn = false              // read on main for Settings

    /// Opens the page in the default browser, starting the server if it's off. `done`: nil, or why it didn't work, on main.
    func openInBrowser(done: @escaping (String?) -> Void) {
        queue.async { [self] in
            waiting.append(done)
            if door != nil { show(); return }
            if listener != nil { return }   // starting
            let p = NWParameters.tcp
            p.requiredLocalEndpoint = .hostPort(host: .ipv4(.loopback), port: .any)
            p.acceptLocalOnly = true
            guard let l = try? NWListener(using: p), let key = secret() else { tell("The page couldn't be started."); return }
            listener = l
            l.newConnectionHandler = { [weak self] in self?.take($0) }
            l.stateUpdateHandler = { [weak self] st in
                guard let self else { return }
                switch st {
                case .ready:
                    guard door == nil, let port = l.port?.rawValue else { return }
                    door = LocalDoor(port: port, key: key); page.ask(idle: nil, now: Date()); refused = 0
                    logLine("messages: the page is open to your browser, on this Mac only (port \(port))")
                    DispatchQueue.main.async { self.isOn = true }
                    show(); watch()
                case .failed(let e):
                    logLine("messages: the page for the browser stopped: \(e)")
                    stopNow()
                    tell("The page couldn't be started: \(e.localizedDescription)")
                default: break
                }
            }
            l.start(queue: queue)
        }
    }

    private func tell(_ why: String?) {
        let all = waiting; waiting = []
        DispatchQueue.main.async { all.forEach { $0(why) } }
    }

    func stop() { queue.async { [self] in if door != nil { logLine("messages: the page is closed to your browser" + (refused > 0 ? " (\(refused) questions refused)" : "")) }; stopNow() } }

    private func stopNow() {
        listener?.stateUpdateHandler = nil; listener?.cancel(); listener = nil; door = nil
        open.values.forEach { $0.cancel() }; open = [:]
        DispatchQueue.main.async { self.isOn = false }
    }

    private func secret() -> String? {
        var b = [UInt8](repeating: 0, count: 32)
        guard SecRandomCopyBytes(kSecRandomDefault, b.count, &b) == errSecSuccess else { return nil }
        return b.map { String(format: "%02x", $0) }.joined()
    }

    private func show() {
        guard let code = secret(), let link = door?.link(code: code, now: Date()), let url = URL(string: link) else { tell("The page couldn't be opened."); return }
        DispatchQueue.main.async { openBrowserPage(url) }
        tell(nil)
    }

    private func watch() {
        queue.asyncAfter(deadline: .now() + 600) { [weak self] in
            guard let self, door != nil else { return }
            if page.isForgotten(Date()) { stop() } else { watch() }
        }
    }

    // ── One question, one answer ──

    private func take(_ c: NWConnection) {
        guard open.count < 40 else { c.cancel(); return }
        let id = ObjectIdentifier(c)
        open[id] = c
        c.stateUpdateHandler = { [weak self] st in
            switch st { case .failed, .cancelled: self?.open[id] = nil; default: break }
        }
        c.start(queue: queue)
        read(c, Data())
        queue.asyncAfter(deadline: .now() + 60) { [weak self] in self?.open[id]?.cancel() }
    }

    private func read(_ c: NWConnection, _ had: Data) {
        c.receive(minimumIncompleteLength: 1, maximumLength: 1 << 20) { [weak self] d, _, over, error in
            guard let self, error == nil else { c.cancel(); return }
            let all = had + (d ?? Data())
            switch readHTTP(all) {
            case .more: if over { c.cancel() } else { read(c, all) }
            case .refused(let n): send(c, n, "text/plain", Data())
            case .request(let r): answer(c, r)
            }
        }
    }

    private func answer(_ c: NWConnection, _ r: HTTPRequest) {
        switch door?.open(r, now: Date()) {
        case .file(let path):
            guard let f = messagesPageFile(path), let d = messagesPageData(f.name) else { send(c, 404, "text/plain", Data()); return }
            send(c, 200, f.type, d)
        case .key(let key):
            page.ask(idle: nil, now: Date())
            send(c, 200, "application/json", (try? JSONSerialization.data(withJSONObject: ["key": key])) ?? Data())
        case .api(let path):
            page.ask(idle: pageIdle(r.body), now: Date())
            MessagesAPI.shared.answer(path, r.body) { [weak self] status, d in self?.queue.async { self?.send(c, status, "application/json", d) } }
        case .refused(let n): refused += 1; send(c, n, "text/plain", Data())
        case nil: c.cancel()
        }
    }

    private func send(_ c: NWConnection, _ status: Int, _ type: String, _ body: Data) {
        c.send(content: httpAnswer(status, type, body), contentContext: .finalMessage, isComplete: true, completion: .contentProcessed { _ in c.cancel() })
    }
}
