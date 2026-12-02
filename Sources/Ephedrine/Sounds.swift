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

struct SoundsPane: View {
    @ObservedObject var settings: AppSettings
    let controller: AppController
    @ObservedObject var ui: SettingsUI

    var body: some View {
        let banner = SettingsBanners.sounds(on: settings.soundsOn, quietHours: settings.soundsQuietOn)
        VStack(alignment: .leading, spacing: 16) {
            SettingsBanner(symbol: SettingsPane.sounds.symbol, headline: banner.headline, sentence: banner.sentence)
            SettingsCard(symbol: "speaker.wave.2", title: "Sounds") {
                SettingsRow("Play sounds", subtitle: "Off, every sound below stays quiet. Notifications aren't affected.") {
                    Toggle("Play sounds", isOn: $settings.soundsOn).toggleStyle(ClayToggleStyle())
                }
            }
            SettingsCard(symbol: "moon", title: "Quiet hours") {
                SettingsRow("No sounds during these hours",
                            subtitle: "For the hours you're asleep. Sounds are also quiet whenever “I'm leaving” is on or the lid is shut. The play buttons below always work.") {
                    Toggle("No sounds during these hours", isOn: $settings.soundsQuietOn).toggleStyle(ClayToggleStyle())
                }
                SettingsRow("From") {
                    DatePicker("From", selection: minutes($settings.soundsQuietFrom), displayedComponents: .hourAndMinute)
                        .labelsHidden()
                }
                .disabled(!settings.soundsQuietOn)
                SettingsRow("Until", subtitle: settings.soundsQuietFrom == settings.soundsQuietTo ? "The same time as From means no quiet hours." : nil,
                            warning: true) {
                    DatePicker("Until", selection: minutes($settings.soundsQuietTo), displayedComponents: .hourAndMinute)
                        .labelsHidden()
                }
                .disabled(!settings.soundsQuietOn)
            }
            .disabled(!settings.soundsOn)
            SettingsCard(symbol: "music.note.list", title: "Which sound for what") {
                ForEach(SoundEvent.allCases, id: \.self) { event in
                    let chosen = settings.sound(for: event)
                    SettingsRow(event.label, subtitle: event.detail) {
                        HStack(spacing: 8) {
                            Picker(event.label, selection: Binding(
                                get: { settings.sound(for: event) },
                                set: { settings.setSound($0, for: event); controller.previewSound($0) })) {
                                Text("None").tag("")
                                // A chosen sound whose file is gone stays listed, so the picker shows what's set.
                                ForEach(ui.soundNames.contains(chosen) || chosen.isEmpty ? ui.soundNames : [chosen] + ui.soundNames,
                                        id: \.self) { Text($0).tag($0) }
                            }
                            .pickerStyle(.menu)
                            Button { controller.previewSound(chosen) } label: { Image(systemName: "play.fill") }
                                .buttonStyle(SettingsButtonStyle())
                                .disabled(chosen.isEmpty)
                                .help("Play it")
                                .accessibilityLabel("Play the sound for: \(event.label)")
                        }
                    }
                    .disabled(!settings.soundsOn)
                }
                SettingsNote("These are the sounds that come with macOS. A sound you add to the Sounds folder in your Library shows up here too.")
            }
        }
        .onAppear { ui.soundNames = installedSoundNames() }
    }

    /// A time of day for the picker, kept as minutes since midnight.
    private func minutes(_ m: Binding<Int>) -> Binding<Date> {
        Binding(get: { Calendar.current.date(bySettingHour: m.wrappedValue / 60, minute: m.wrappedValue % 60, second: 0, of: Date()) ?? Date() },
                set: { m.wrappedValue = minuteOfDay($0) })
    }
}
