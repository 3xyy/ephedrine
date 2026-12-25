import Foundation
import EphedrineCore

// Codex's usage limits, asked of its CLI (core CodexUsage.swift).

private func codexBinary() -> String? {
    (["/opt/homebrew/bin", "/usr/local/bin", "\(home)/.local/bin", "\(home)/.bun/bin", "\(home)/.npm-global/bin"].map { $0 + "/codex" }
        + ["/Applications/Codex.app/Contents/Resources/codex"]).first { fm.isExecutableFile(atPath: $0) }
}

/// Runs `codex app-server` until it has answered (about half a second), at
/// most 15 s. Its input has to stay open: at the end of it, it quits unanswered.
private func readCodexLimits(_ binary: String) -> [String: Any]? {
    let p = Process(), input = Pipe(), output = Pipe()
    p.executableURL = URL(fileURLWithPath: binary)
    p.arguments = ["app-server"]
    p.currentDirectoryURL = URL(fileURLWithPath: home)
    // An npm-installed codex is a node script: node sits beside it, not on an app's PATH.
    p.environment = ProcessInfo.processInfo.environment.merging(
        ["PATH": (binary as NSString).deletingLastPathComponent + ":/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin"]) { $1 }
    p.standardInput = input; p.standardOutput = output; p.standardError = FileHandle.nullDevice
    guard (try? p.run()) != nil else { return nil }
    defer {
        p.terminate()
        try? input.fileHandleForWriting.close(); try? output.fileHandleForReading.close()   // now, not when they're freed
    }
    // Should it quit early, a write must fail rather than end Ephedrine (SIGPIPE).
    _ = fcntl(input.fileHandleForWriting.fileDescriptor, F_SETNOSIGPIPE, 1)
    guard (try? input.fileHandleForWriting.write(contentsOf: Data(codexUsageRequest.utf8))) != nil else { return nil }

    let answered = DispatchSemaphore(value: 0), lock = NSLock()
    var done = false, result: [String: Any]?
    var buffer = Data()
    output.fileHandleForReading.readabilityHandler = { h in
        let d = h.availableData
        lock.lock(); defer { lock.unlock() }
        guard !done else { return }
        buffer.append(d)
        let text = String(decoding: buffer, as: UTF8.self)
        // Whole lines only: the answer may come in pieces.
        if let end = text.lastIndex(of: "\n"), codexAnswered(output: String(text[..<end])) {
            done = true
            result = codexRateLimits(output: String(text[..<end]))   // nil for an error: signed out, say
        }
        if d.isEmpty { done = true }
        if done { answered.signal() }
    }
    _ = answered.wait(timeout: .now() + 15)
    output.fileHandleForReading.readabilityHandler = nil
    lock.lock(); defer { lock.unlock() }
    return result
}

extension AppController {
    /// Claude's limits, then Codex's, as every list shows them.
    var allUsageLimits: [UsageLimit] { usageLimits + (settings.codexUsage ? codexLimits : []) }

    func askCodexUsage(menuOpening: Bool = false, force: Bool = false) {
        guard settings.codexUsage, settings.setupDone, !codexAsking, let binary = codexBinary(),
              fm.fileExists(atPath: "\(home)/.codex"),
              force || codexUsageDue(lastAsked: codexAskedAt, menuOpening: menuOpening, codexWorkedSince: codexWorkedSince,
                                     resets: codexLimits.compactMap(\.resetsAt), every: usagePauseOn ? 180 : 600, now: Date())
        else { return }
        codexAsking = true; codexAskedAt = Date(); codexWorkedSince = false
        DispatchQueue.global(qos: .utility).async { [weak self] in
            let limits = readCodexLimits(binary).map { parseCodexUsage($0, now: Date()) }
            DispatchQueue.main.async {
                guard let self else { return }
                self.codexAsking = false
                guard let limits else {   // offline or signed out: keep the last good numbers, while they can be true
                    self.codexLimits.removeAll { ($0.resetsAt ?? .distantFuture) < Date() }
                    return
                }
                self.codexLimits = limits
                self.maybeAlertUsage()
                self.updateUsageView()
            }
        }
    }
}
