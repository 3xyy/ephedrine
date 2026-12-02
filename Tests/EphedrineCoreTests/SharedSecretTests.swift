import Testing
import Foundation
@testable import EphedrineCore

// ── The copy of a saved password that survives updates ──

@Test func aSharedSecretComesBackAsItWentIn() {
    for secret in ["hunter2", "p w\"x\\y'z ü", "abcdef0123", "hex:7061", " leading and trailing ", "日本語🔑", "a\nb"] {
        #expect(SharedSecret.decode(SharedSecret.encode(secret)) == secret, "\(secret)")
        // The security tool prints its answer with a newline after it.
        #expect(SharedSecret.decode(SharedSecret.encode(secret) + "\n") == secret, "\(secret)")
    }
}

@Test func whatIsStoredIsPlainAsciiWhateverThePassword() {
    // `security find-generic-password -w` prints anything else as hex digits,
    // which can't be told from a password made of hex digits.
    let stored = SharedSecret.encode("p w\"x ü")
    #expect(stored.hasPrefix("hex:"))
    #expect(stored.unicodeScalars.allSatisfy { $0.isASCII && $0.value > 0x20 && $0.value < 0x7f })
}

@Test func onlyOurOwnFormatIsRead() {
    #expect(SharedSecret.decode("") == nil)
    #expect(SharedSecret.decode("hunter2") == nil)            // not ours
    #expect(SharedSecret.decode("68756e74657232") == nil)     // bare hex: not ours either
    #expect(SharedSecret.decode("hex:zz") == nil)
    #expect(SharedSecret.decode("hex:abc") == nil)            // odd number of digits
    #expect(SharedSecret.decode("hex:ff") == nil)             // not text
    #expect(SharedSecret.decode("hex:") == nil)               // an empty password is "none saved"
}

@Test func theLineForTheSecurityToolHoldsNoPlainSecretAndNothingToQuote() {
    let secret = "s3cret pass\"word"
    let line = SharedSecret.addLine(service: "ephedrine-cmux", account: "socket", secret: secret)
    #expect(line.hasPrefix("add-generic-password -U -s ephedrine-cmux-shared -a "))
    #expect(line.hasSuffix("\n") && line.dropLast().split(separator: " ").count == 8)
    #expect(!line.contains(secret) && !line.contains("s3cret"))
    // What goes in after -X is the stored form, as hex.
    let digits = Array(line.dropLast().split(separator: " ")[7])
    let bytes = stride(from: 0, to: digits.count - 1, by: 2).compactMap { UInt8(String(digits[$0...$0 + 1]), radix: 16) }
    #expect(digits.count % 2 == 0 && String(bytes: bytes, encoding: .utf8) == SharedSecret.encode(secret))
    // Every word is letters, digits and dashes: nothing the tool's own parsing could split or unquote.
    #expect(line.dropLast().unicodeScalars.allSatisfy { CharacterSet.alphanumerics.contains($0) && $0.isASCII || $0 == "-" || $0 == " " })
    // The account can be a Wi-Fi name with anything in it.
    let wifi = SharedSecret.addLine(service: "ephedrine-hotspot", account: "Uv's \"iPhone\" 📱", secret: secret)
    #expect(wifi.dropLast().unicodeScalars.allSatisfy { CharacterSet.alphanumerics.contains($0) && $0.isASCII || $0 == "-" || $0 == " " })
    #expect(wifi.dropLast().split(separator: " ").count == 8)
}

@Test func findingAndDeletingNameTheSameItemAsAdding() {
    let line = SharedSecret.addLine(service: "ephedrine-hotspot", account: "My iPhone", secret: "x")
    let words = line.dropLast().split(separator: " ").map(String.init)
    let find = SharedSecret.findArgs(service: "ephedrine-hotspot", account: "My iPhone")
    let delete = SharedSecret.deleteArgs(service: "ephedrine-hotspot", account: "My iPhone")
    #expect(find == ["find-generic-password", "-s", words[3], "-a", words[5], "-w"])
    #expect(delete == ["delete-generic-password", "-s", words[3], "-a", words[5]])
    // Two accounts never share an item.
    #expect(SharedSecret.findArgs(service: "ephedrine-hotspot", account: "My iPhone")
            != SharedSecret.findArgs(service: "ephedrine-hotspot", account: "my iphone"))
}

@Test func theSharedCopyIsOnlyAskedForWhenOursCantBeRead() {
    var asked = 0
    func shared(_ s: String?) -> () -> String? { { asked += 1; return s } }
    #expect(SecretRead.found("mine").orShared(shared("copy")) == .found("mine"))
    #expect(asked == 0)
    // After an update macOS won't let the new build read its own item (-25293).
    #expect(SecretRead.unreadable(-25293).orShared(shared("copy")) == .found("copy"))
    #expect(SecretRead.missing.orShared(shared("copy")) == .found("copy"))
    #expect(asked == 2)
    // No copy either: the answer stays what it was, so the warning still shows.
    #expect(SecretRead.unreadable(-25293).orShared(shared(nil)) == .unreadable(-25293))
    #expect(SecretRead.missing.orShared(shared(nil)) == .missing)
}

// ── Quiet hours ──

@Test func quietHoursWithinOneDay() {
    #expect(!inQuietHours(minuteOfDay: 12 * 60 + 59, from: 13 * 60, to: 15 * 60))
    #expect(inQuietHours(minuteOfDay: 13 * 60, from: 13 * 60, to: 15 * 60))
    #expect(inQuietHours(minuteOfDay: 14 * 60 + 59, from: 13 * 60, to: 15 * 60))
    #expect(!inQuietHours(minuteOfDay: 15 * 60, from: 13 * 60, to: 15 * 60))
}

@Test func quietHoursAcrossMidnight() {
    let from = 23 * 60, to = 8 * 60
    #expect(!inQuietHours(minuteOfDay: 22 * 60 + 59, from: from, to: to))
    #expect(inQuietHours(minuteOfDay: 23 * 60, from: from, to: to))
    #expect(inQuietHours(minuteOfDay: 0, from: from, to: to))
    #expect(inQuietHours(minuteOfDay: 7 * 60 + 59, from: from, to: to))
    #expect(!inQuietHours(minuteOfDay: 8 * 60, from: from, to: to))
    #expect(!inQuietHours(minuteOfDay: 12 * 60, from: from, to: to))
}

@Test func theSameStartAndEndIsNoQuietTimeAtAll() {
    for m in [0, 1, 720, 1439] { #expect(!inQuietHours(minuteOfDay: m, from: 720, to: 720)) }
}

@Test func minuteOfDayIsOnTheLocalClock() {
    var cal = Calendar(identifier: .gregorian)
    cal.timeZone = TimeZone(identifier: "America/Los_Angeles")!
    // 2026-12-01T07:51:50Z is 11:51 PM the evening before in Los Angeles.
    let glass = ISO8601DateFormatter().date(from: "2026-12-01T07:51:50Z")!
    #expect(minuteOfDay(glass, calendar: cal) == 23 * 60 + 51)
    cal.timeZone = TimeZone(identifier: "UTC")!
    #expect(minuteOfDay(glass, calendar: cal) == 7 * 60 + 51)
}

@Test func quietSettingsStartOffAndAreRemembered() {
    let name = "ephedrine-test-\(UUID().uuidString)"
    let d = UserDefaults(suiteName: name)!
    d.removePersistentDomain(forName: name)
    let s = AppSettings(defaults: d)
    #expect(!s.soundsQuietOn && s.soundsQuietFrom == 23 * 60 && s.soundsQuietTo == 8 * 60)
    #expect(!s.keepPasswordsAcrossUpdates)
    s.soundsQuietOn = true; s.soundsQuietFrom = 0; s.soundsQuietTo = 9 * 60; s.keepPasswordsAcrossUpdates = true
    let again = AppSettings(defaults: d)
    #expect(again.soundsQuietOn && again.soundsQuietFrom == 0 && again.soundsQuietTo == 9 * 60)
    #expect(again.keepPasswordsAcrossUpdates)
    // A value that isn't a minute of the day falls back to the default.
    d.set(5000, forKey: "soundsQuietFrom"); d.set(-3, forKey: "soundsQuietTo")
    let odd = AppSettings(defaults: d)
    #expect(odd.soundsQuietFrom == 23 * 60 && odd.soundsQuietTo == 8 * 60)
}
