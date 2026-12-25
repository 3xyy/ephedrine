import Testing
@testable import EphedrineCore
import Foundation

/// Settings for one test, in a file of the temporary folder. A suite with a name
/// leaves a file in ~/Library/Preferences for good, removePersistentDomain or
/// not. On 2026-12-23 there were 6,000 of ours, and macOS's preferences had stopped working.
func scratchDefaults() -> UserDefaults {
    UserDefaults(suiteName: FileManager.default.temporaryDirectory.appendingPathComponent("ephedrine-tests/\(UUID().uuidString)").path)!
}

@Test func noTestLeavesSettingsInYourPreferences() throws {
    let tests = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
    for f in try FileManager.default.contentsOfDirectory(at: tests, includingPropertiesForKeys: nil) where f.pathExtension == "swift" && f.lastPathComponent != "ScratchDefaults.swift" {
        #expect(!(try String(contentsOf: f, encoding: .utf8)).contains("UserDefaults(suiteName"), "\(f.lastPathComponent): use scratchDefaults()")
    }
    let d = scratchDefaults()
    d.set(true, forKey: "kept")
    #expect(d.synchronize() && d.bool(forKey: "kept"))
}
