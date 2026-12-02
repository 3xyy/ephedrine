import Foundation

// A copy of a saved password that survives app updates. macOS ties a keychain
// item to the exact build that saved it, so after every update (the app is
// ad-hoc or self-signed) the new build can't read its own item (-25293) and
// the owner has to type the password again. Until they do, nothing in cmux is
// watched: on 2026-12-01 that left an API error unanswered all morning. With
// "Keep saved passwords across updates" on, a second copy goes into a separate
// keychain item written and read by macOS's own `security` tool, which no
// update changes. The price, said next to the switch: any program running as
// the owner can read that copy the same way, without being asked.

/// What reading the app's own keychain item gave.
public enum SecretRead: Equatable, Sendable {
    case found(String)
    case missing              // nothing saved
    case unreadable(Int32)    // there, but macOS would have to ask (or failed): the OSStatus

    /// The shared copy stands in when the app's own item can't be read. It's
    /// only asked for then (asking runs a tool), and with no copy the answer
    /// stays what it was, so the "can't read the password" warning still shows.
    public func orShared(_ shared: () -> String?) -> SecretRead {
        if case .found = self { return self }
        return shared().map(SecretRead.found) ?? self
    }
}

public enum SharedSecret {
    public static let tool = "/usr/bin/security"

    private static func hex<S: Sequence>(_ bytes: S) -> String where S.Element == UInt8 {
        bytes.map { String(format: "%02x", $0) }.joined()
    }

    private static func bytes(fromHex s: Substring) -> [UInt8]? {
        guard s.count % 2 == 0 else { return nil }
        var out: [UInt8] = []
        var i = s.startIndex
        while i < s.endIndex {
            let j = s.index(i, offsetBy: 2)
            guard let b = UInt8(s[i..<j], radix: 16) else { return nil }
            out.append(b); i = j
        }
        return out
    }

    /// The shared copy's own item, never the app's (that one can't be updated without macOS asking).
    public static func service(_ own: String) -> String { own + "-shared" }

    /// The account as hex: a Wi-Fi name can hold spaces and quotes, and the
    /// line for the tool must have nothing in it to quote.
    public static func accountToken(_ account: String) -> String { hex(account.utf8) }

    /// What's stored: "hex:" and the password's bytes as hex. The tool prints
    /// plain ASCII as it is and anything else as bare hex digits, which
    /// couldn't be told from a password made of hex digits.
    public static func encode(_ secret: String) -> String { "hex:" + hex(secret.utf8) }

    /// The password from what `find-generic-password -w` printed, or nil when
    /// that isn't a copy this app stored.
    public static func decode(_ toolOutput: String) -> String? {
        let s = toolOutput.trimmingCharacters(in: .newlines)
        guard s.hasPrefix("hex:") else { return nil }
        let digits = s.dropFirst(4)
        guard !digits.isEmpty, let b = bytes(fromHex: digits) else { return nil }
        return String(bytes: b, encoding: .utf8)
    }

    /// One line for `security -i`, which reads commands from its input: the
    /// secret never appears in any program's arguments, where `ps` shows them.
    public static func addLine(service own: String, account: String, secret: String) -> String {
        "add-generic-password -U -s \(service(own)) -a \(accountToken(account)) -X \(hex(encode(secret).utf8))\n"
    }

    public static func findArgs(service own: String, account: String) -> [String] {
        ["find-generic-password", "-s", service(own), "-a", accountToken(account), "-w"]
    }

    public static func deleteArgs(service own: String, account: String) -> [String] {
        ["delete-generic-password", "-s", service(own), "-a", accountToken(account)]
    }
}
