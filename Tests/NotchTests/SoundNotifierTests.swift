import Foundation
import Testing
@testable import Notch

private func makeSoundDefaults() -> (UserDefaults, String) {
    let suite = "NotchSoundTests." + UUID().uuidString
    let defaults = UserDefaults(suiteName: suite)!
    defaults.removePersistentDomain(forName: suite)
    return (defaults, suite)
}

@Suite("Sound notifications")
@MainActor
struct SoundNotifierTests {
    @Test func defaultsAndPersistenceRoundTrip() {
        let (defaults, suite) = makeSoundDefaults()
        defer { defaults.removePersistentDomain(forName: suite) }

        var played: [String] = []
        let settings = SoundSettings(defaults: defaults, playSound: { played.append($0) })

        #expect(settings.calendarEnabled)
        #expect(settings.remindersEnabled)
        #expect(settings.agentsEnabled)
        #expect(settings.calendarSound == .glass)
        #expect(settings.remindersSound == .ping)
        #expect(settings.agentsSound == .pop)

        settings.setEnabled(.reminders, false)
        settings.setPreset(.hero, for: .calendar)
        settings.setPreset(.submarine, for: .agents)

        let reloaded = SoundSettings(defaults: defaults, playSound: { played.append($0) })
        #expect(reloaded.isEnabled(.calendar))
        #expect(!reloaded.isEnabled(.reminders))
        #expect(reloaded.isEnabled(.agents))
        #expect(reloaded.preset(for: .calendar) == .hero)
        #expect(reloaded.preset(for: .agents) == .submarine)

        reloaded.play(for: .calendar)
        reloaded.play(for: .reminders)
        reloaded.play(for: .agents)
        #expect(played == ["Hero", "Submarine"])
    }

    @Test func suppressesDuringQuietOrPrivateAndAllowsPreview() {
        let (defaults, suite) = makeSoundDefaults()
        defer { defaults.removePersistentDomain(forName: suite) }

        var played: [String] = []
        let settings = SoundSettings(defaults: defaults, playSound: { played.append($0) })

        settings.play(for: .calendar, suppressed: true)
        settings.play(for: .agents, suppressed: true)
        #expect(played.isEmpty)

        settings.preview(.tink)
        #expect(played == ["Tink"])
    }
}
