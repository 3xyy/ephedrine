import Foundation
import Security
import EphedrineCore

/// Generic passwords in the login keychain, shared by the cmux socket password
/// and the iPhone hotspot password.
enum Keychain {
    typealias Read = SecretRead   // found / missing / unreadable(OSStatus)

    private static func item(_ service: String, _ account: String) -> [String: Any] {
        [kSecClass as String: kSecClassGenericPassword,
         kSecAttrService as String: service,
         kSecAttrAccount as String: account]
    }

    // SecKeychainSetUserInteractionAllowed is deprecated, so it's looked up at
    // run time. It's a process-wide switch: reads take the lock so two threads
    // can't restore it under each other.
    private typealias GetAllowed = @convention(c) (UnsafeMutablePointer<DarwinBoolean>) -> OSStatus
    private typealias SetAllowed = @convention(c) (Bool) -> OSStatus
    private static let interactionLock = NSLock()
    private static let rtldDefault = UnsafeMutableRawPointer(bitPattern: -2)   // RTLD_DEFAULT
    private static let getAllowed = dlsym(rtldDefault, "SecKeychainGetUserInteractionAllowed")
        .map { unsafeBitCast($0, to: GetAllowed.self) }
    private static let setAllowed = dlsym(rtldDefault, "SecKeychainSetUserInteractionAllowed")
        .map { unsafeBitCast($0, to: SetAllowed.self) }

    /// Never shows a dialog: with interaction off, an item macOS would ask about
    /// fails with errSecInteractionNotAllowed or errSecAuthFailed, which comes
    /// back as `unreadable` (not as "not found"). If the switch can't be found,
    /// the read isn't made at all.
    static func read(service: String, account: String) -> Read {
        guard let setAllowed else { return .unreadable(errSecUnimplemented) }
        interactionLock.lock(); defer { interactionLock.unlock() }
        var was = DarwinBoolean(true)
        _ = getAllowed?(&was)
        _ = setAllowed(false)
        defer { _ = setAllowed(was.boolValue) }
        var q = item(service, account)
        q[kSecReturnData as String] = true
        q[kSecMatchLimit as String] = kSecMatchLimitOne
        var out: CFTypeRef?
        let status = SecItemCopyMatching(q as CFDictionary, &out)
        if status == errSecItemNotFound { return .missing }
        guard status == errSecSuccess else { return .unreadable(status) }
        guard let data = out as? Data, let pw = String(data: data, encoding: .utf8) else { return .unreadable(errSecDecode) }
        return .found(pw)
    }

    /// Add the password, or update it when the item exists. Main thread only:
    /// updating an item can make macOS ask, and nothing may wait on that answer.
    static func save(service: String, account: String, label: String, password: String) -> OSStatus {
        dispatchPrecondition(condition: .onQueue(.main))
        let data = Data(password.utf8)
        func attempt() -> OSStatus {
            var add = item(service, account)
            add[kSecValueData as String] = data
            add[kSecAttrLabel as String] = label
            let s = SecItemAdd(add as CFDictionary, nil)
            guard s == errSecDuplicateItem else { return s }
            return SecItemUpdate(item(service, account) as CFDictionary, [kSecValueData as String: data] as CFDictionary)
        }
        let s = attempt()
        // A read on another thread had interaction switched off at that moment:
        // wait for it to finish (reads are quick), then try once more.
        guard s == errSecInteractionNotAllowed else { return s }
        interactionLock.lock(); interactionLock.unlock()
        return attempt()
    }

    /// Remove the item; already gone counts as done. Main thread only, like save,
    /// and retried once the same way when a read had interaction switched off.
    static func delete(service: String, account: String) -> OSStatus {
        dispatchPrecondition(condition: .onQueue(.main))
        func attempt() -> OSStatus {
            let s = SecItemDelete(item(service, account) as CFDictionary)
            return s == errSecItemNotFound ? errSecSuccess : s
        }
        let s = attempt()
        guard s == errSecInteractionNotAllowed else { return s }
        interactionLock.lock(); interactionLock.unlock()
        return attempt()
    }

    /// The app's own item, or the copy that survives updates when that one
    /// can't be read (SharedKeychain; nothing unless the owner switched it on).
    static func readKept(service: String, account: String) -> Read {
        read(service: service, account: account).orShared { SharedKeychain.read(service: service, account: account) }
    }
}

/// The copy of a saved password that survives updates (see SharedSecret):
/// a separate keychain item written and read by macOS's own `security` tool.
/// Only while "Keep saved passwords across updates" is on. Running the tool
/// takes a moment, so it's never done on the main thread: there a read gives
/// the last answer, and saves and deletes are handed to a queue.
enum SharedKeychain {
    private static let lock = NSLock()
    private static var on = false
    private static var answers: [String: (value: String?, at: Date)] = [:]
    private static let keepAnswerFor: TimeInterval = 600
    static let queue = DispatchQueue(label: "ephedrine.sharedkeychain")

    static var enabled: Bool {
        get { lock.lock(); defer { lock.unlock() }; return on }
        set { lock.lock(); on = newValue; answers.removeAll(); lock.unlock() }
    }

    private static func key(_ service: String, _ account: String) -> String { service + "\u{0}" + account }

    private static func find(_ service: String, _ account: String) -> String? {
        let r = runProcess(SharedSecret.tool, SharedSecret.findArgs(service: service, account: account), timeout: 5)
        guard !r.timedOut, r.status == 0 else { return nil }
        return SharedSecret.decode(r.out)   // never logged
    }

    static func read(service: String, account: String) -> String? {
        guard enabled else { return nil }
        let k = key(service, account)
        lock.lock()
        let known = answers[k]
        lock.unlock()
        if let known, Date().timeIntervalSince(known.at) < keepAnswerFor { return known.value }
        if Thread.isMainThread { return known?.value }
        let value = find(service, account)
        lock.lock(); answers[k] = (value, Date()); lock.unlock()
        return value
    }

    /// Store the copy and read it back. False when it isn't there afterwards. Not on the main thread.
    static func save(service: String, account: String, secret: String) -> Bool {
        let line = SharedSecret.addLine(service: service, account: account, secret: secret)
        let r = runProcess(SharedSecret.tool, ["-i"], input: Data(line.utf8), timeout: 5)
        let stored = !r.timedOut && r.status == 0 && find(service, account) == secret
        lock.lock(); answers[key(service, account)] = (stored ? secret : nil, Date()); lock.unlock()
        return stored
    }

    /// Remove the copy; already gone counts as done. Not on the main thread.
    static func delete(service: String, account: String) {
        _ = runProcess(SharedSecret.tool, SharedSecret.deleteArgs(service: service, account: account), timeout: 5)
        lock.lock(); answers[key(service, account)] = (nil, Date()); lock.unlock()
    }
}

extension AppController {
    /// After a password is saved (or, with "", removed): do the same to the copy
    /// that survives updates. Off the main thread; only the outcome is logged.
    /// A removal always goes through, so no copy is left behind once the switch is off.
    func keepSharedCopy(service: String, account: String, secret: String, what: String) {
        let on = settings.keepPasswordsAcrossUpdates
        guard on || secret.isEmpty else { return }
        SharedKeychain.queue.async {
            if secret.isEmpty {
                SharedKeychain.delete(service: service, account: account)
            } else if SharedKeychain.save(service: service, account: account, secret: secret) {
                logLine("\(what): kept a copy that survives updates")
            } else {
                logLine("\(what): couldn't keep a copy that survives updates (the security tool didn't store it)")
            }
        }
    }

    /// The switch changed (or the app just started). On: copy the passwords the
    /// app can read right now. Off: remove every copy.
    func applyKeepPasswords(changed: Bool) {
        let on = settings.keepPasswordsAcrossUpdates
        SharedKeychain.enabled = on
        guard changed else { return }
        logLine("keep saved passwords across updates \(on ? "on" : "off")")
        let ssid = settings.hotspotSSID
        let items = [(CmuxKeychain.service, CmuxKeychain.account, "cmux password")]
            + (ssid.isEmpty ? [] : [(HotspotKeychain.service, ssid, "hotspot password")])
        SharedKeychain.queue.async { [weak self] in
            for (service, account, what) in items {
                if !on { SharedKeychain.delete(service: service, account: account); continue }
                switch Keychain.read(service: service, account: account) {
                case .found(let pw) where !pw.isEmpty:
                    logLine(SharedKeychain.save(service: service, account: account, secret: pw)
                            ? "\(what): kept a copy that survives updates"
                            : "\(what): couldn't keep a copy that survives updates (the security tool didn't store it)")
                case .unreadable:
                    logLine("\(what): can't be read right now, so there's nothing to copy until it's saved again")
                default: break
                }
            }
            DispatchQueue.main.async { self?.refreshCmux() }
        }
    }
}
