import Cocoa
import SwiftUI
import EphedrineCore

// ── Sound effects (SoundEvent, SoundGate and SessionWatch have the rules) ──

/// Where NSSound(named:) looks: macOS's own sounds, and any the owner added.
let soundFolders = ["/System/Library/Sounds", "/Library/Sounds", "\(home)/Library/Sounds"]

func installedSoundNames() -> [String] {
    soundNames(inFolders: soundFolders.map { (try? FileManager.default.contentsOfDirectory(atPath: $0)) ?? [] })
}

/// Plays a sound by name at the Mac's volume. NSSound(named:) hands back one
/// shared instance, and play() does nothing while that one is still playing,
/// so each play gets its own copy, kept until it's done. Main thread only.
final class SoundPlayer: NSObject, NSSoundDelegate {
    private var playing: [NSSound] = []

    @discardableResult func play(_ name: String) -> Bool {
        guard let sound = NSSound(named: name)?.copy() as? NSSound else { return false }
        sound.delegate = self
        guard sound.play() else { return false }
        playing.append(sound)
        return true
    }

    func sound(_ sound: NSSound, didFinishPlaying flag: Bool) {
        playing.removeAll { $0 === sound }
    }
}

extension AppController {
    /// Play the event's sound if it has one and nothing is in the way (SoundGate).
    /// Any thread: the scan queue finds limits and gives up on retries.
    func playSound(_ event: SoundEvent) {
        guard Thread.isMainThread else {
            DispatchQueue.main.async { [weak self] in self?.playSound(event) }
            return
        }
        // Quiet hours, and "I'm leaving": you've said you're not there.
        let quiet = awayMode || (settings.soundsQuietOn
            && inQuietHours(minuteOfDay: minuteOfDay(Date()), from: settings.soundsQuietFrom, to: settings.soundsQuietTo))
        guard let name = soundGate.sound(for: event, on: settings.soundsOn, chosen: settings.sound(for: event),
                                         fullyAwake: fullyAwake, lidShutAlone: lidClosedNow() && !externalDisplayActive(),
                                         quiet: quiet, now: Date()) else { return }
        let played = soundPlayer.play(name)
        logLine("sound: \(name) (\(event.rawValue))" + (played ? "" : ", but it couldn't be played"))
    }

    /// Settings: hear a sound as it's picked, whatever the switch says.
    func previewSound(_ name: String) {
        guard !name.isEmpty else { return }
        soundPlayer.play(name)
    }
}
