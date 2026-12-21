import SwiftUI

struct LevelHUD: Equatable {
    enum Kind: Equatable {
        case volume, mute, brightness, keyboard, contrast

        var title: String {
            switch self {
            case .volume: "Громкость"
            case .mute: "Звук выключен"
            case .brightness: "Яркость"
            case .keyboard: "Подсветка клавиш"
            case .contrast: "Контраст"
            }
        }
    }

    let kind: Kind
    let level: Double?
    let locked: Bool

    init(_ kind: Kind, _ level: Double?, locked: Bool = false) {
        self.kind = kind
        self.level = kind == .mute ? 0 : BetterDisplayPayload.fraction(value: level, maxValue: 1)
        self.locked = locked
    }

    init?(osd: OsdNotification) {
        let target = osd.controlTarget?.lowercased() ?? ""
        let kind: Kind
        if osd.systemIconID == 4 { kind = .mute }
        else if target.contains("keyboard") { kind = .keyboard }
        else if target.contains("contrast") { kind = .contrast }
        else if osd.systemIconID == 3 || target.contains("volume") { kind = .volume }
        else if target.contains("mute") { kind = .mute }
        else if osd.systemIconID == 1 || target.contains("brightness") || target.contains("backlight") { kind = .brightness }
        else { return nil }
        let level = BetterDisplayPayload.fraction(value: osd.value, maxValue: osd.maxValue)
        guard level != nil || kind == .mute || osd.lock == true else { return nil }
        self.init(kind, level, locked: osd.lock == true)
    }

    var symbol: String {
        switch kind {
        case .mute: "speaker.slash.fill"
        case .brightness: "sun.max.fill"
        case .keyboard: "light.max"
        case .contrast: "circle.lefthalf.filled"
        case .volume:
            switch level ?? 0 {
            case 0: "speaker.fill"
            case ..<0.34: "speaker.wave.1.fill"
            case ..<0.67: "speaker.wave.2.fill"
            default: "speaker.wave.3.fill"
            }
        }
    }

    var detail: String {
        if locked { return "Заблокировано" }
        return level.map { "\(Int(($0 * 100).rounded()))%" } ?? ""
    }

    var activity: Activity {
        Activity(symbol: symbol, title: kind.title, detail: detail, section: .now,
                 priority: 0, source: "controls.level", hud: self, includeInNotifications: false)
    }
}
