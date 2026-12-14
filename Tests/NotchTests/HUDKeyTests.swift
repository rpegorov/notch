import AppKit
import Testing
@testable import Notch

@Test func HUDKeySequenceOwnsOnlySuccessfulPresses() {
    var input = HUDKeySequence()
    var events: [HUDKey] = []
    func send(_ data: Int, _ flags: NSEvent.ModifierFlags = []) -> Bool {
        input.consume(data: data, modifiers: flags) { key, _ in
            events.append(key)
            return key != .brighter
        }
    }
    #expect(send(0x0a00))
    #expect(send(0x0a01))
    #expect(send(0x0b00))
    #expect(!send(0x0b00))
    #expect(!send(0x20a00))
    #expect(!send(0x20a01))
    #expect(!send(0x20b00))
    #expect(!send(0x100a00))
    #expect(!send(0x10a00, .option))
    #expect(!send(0x10a00, .command))
    #expect(send(0x70a00))
    #expect(send(0x70a01))
    #expect(send(0x70b00))
    #expect(events == [.louder, .louder, .brighter, .mute])
}

@Test func HUDKeyFineAdjustmentAndBounds() {
    var input = HUDKeySequence()
    var level = 0.5
    let handled = input.consume(data: 0x30a00, modifiers: [.option, .shift, .function]) { key, fine in
        level = key.adjusted(level, fine: fine)
        return true
    }
    #expect(handled)
    #expect(level == 0.484375)
    #expect(HUDKey.louder.adjusted(0.99, fine: false) == 1)
    #expect(HUDKey.dimmer.adjusted(0.02, fine: false) == 0)
}

@Test func HUDSizePreservesInsetAndOtherCards() {
    let edge = TopEdge(
        frame: CGRect(x: 0, y: 0, width: 1440, height: 900),
        inset: 32,
        leftEnd: 620,
        rightStart: 820
    )
    let hudEvent = LevelHUD(.brightness, 0.4).activity

    let inlineRect = edge.rect(.card(hudEvent), hudStyle: .inline)
    #expect(inlineRect.width == 200 + 2 * HUDStyle.inline.earWidth + 2 * NotchShape.closedEarFillet)
    #expect(inlineRect.height == 32)
    #expect(inlineRect.midX == 720)

    let pillRect = edge.rect(.card(hudEvent), hudStyle: .pill)
    #expect(pillRect.size == CGSize(width: 216, height: 34))

    let bottomBarRect = edge.rect(.card(hudEvent), hudStyle: .bottomBar)
    #expect(bottomBarRect.width == max(200 + 24, 224) + 2 * NotchShape.closedEarFillet)
    #expect(bottomBarRect.height == 52)

    let notchless = TopEdge(
        frame: CGRect(x: 0, y: 0, width: 1920, height: 1080),
        inset: 0,
        leftEnd: nil,
        rightStart: nil
    )
    #expect(notchless.effectiveHUDStyle(.inline) == .pill)
    #expect(notchless.rect(.card(hudEvent), hudStyle: .inline).size == CGSize(width: 216, height: 34))

    let ordinary = Activity(symbol: "play", title: "Test", detail: "", section: .now)
    #expect(
        edge.rect(.card(ordinary)).size
            == CGSize(width: 348 + 2 * NotchShape.closedEarFillet, height: 96)
    )
}

@Test func HUDStyleMigrationResolvesLegacyAndUnknownValues() {
    #expect(HUDStyle.resolve(rawValue: "inline") == .inline)
    #expect(HUDStyle.resolve(rawValue: "contour") == .inline)
    #expect(HUDStyle.resolve(rawValue: "line") == .inline)
    #expect(HUDStyle.resolve(rawValue: "pill") == .pill)
    #expect(HUDStyle.resolve(rawValue: "dial") == .pill)
    #expect(HUDStyle.resolve(rawValue: "bottomBar") == .bottomBar)
    #expect(HUDStyle.resolve(rawValue: "segments") == .bottomBar)
    #expect(HUDStyle.resolve(rawValue: nil) == .inline)
    #expect(HUDStyle.resolve(rawValue: "unknown") == .inline)
    #expect(HUDStyle.resolve(rawValue: "") == .inline)
}

@Test func HUDFloatingGeometryFollowsVisibleDisplay() {
    let frame = CGRect(x: -1440, y: 85, width: 1440, height: 800)
    let size = HUDStyle.pill.size
    let upper = HUDPosition.floating.rect(size: size, visible: frame)
    let lower = HUDPosition.bottom.rect(size: size, visible: frame)
    #expect(upper.midX == frame.midX)
    #expect(lower.midX == frame.midX)
    #expect(upper.maxY == frame.maxY - 12)
    #expect(lower.minY == frame.minY + 48)
    #expect(frame.contains(upper) && frame.contains(lower))
}
