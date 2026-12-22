import Foundation
import Testing
@testable import EphedrineCore

/// Asks real shells: whatever a folder is called, the quoted name is one word again.
@Test(arguments: ["/bin/sh", "/bin/zsh", "/bin/bash"])
func aQuotedNameStaysOneWord(shell: String) throws {
    for name in ["/w/it's", "/w/a'\u{301}; echo no; '\u{301}b", "/w/$(echo no) `echo no` \"x\" !!", "/w/a\\'; echo no; '", "/w/'\u{200D}'\u{FE0F}; echo no; '"] {
        let p = Process(), out = Pipe()
        p.executableURL = URL(fileURLWithPath: shell)
        p.arguments = ["-c", "printf '%s' " + shellQuoted(name)]
        p.standardOutput = out; p.standardError = out
        try p.run(); p.waitUntilExit()
        #expect(out.fileHandleForReading.readDataToEndOfFile() == Data(name.utf8))
    }
}
