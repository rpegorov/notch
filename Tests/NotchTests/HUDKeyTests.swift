import AppKit
import Testing
@testable import Notch

@Test func HUDKeySequenceOwnsOnlySuccessfulPresses() {
    var input = HUDKeySequence()
    var events: [HUDKey] = []
    func send(_ data: Int, _ flags: NSEvent.ModifierFlags = []) -> Bool {
        input.consume(data: data, modifiers: flags) { key, fine in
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
    let edge = TopEdge(frame: CGRect(x: 0, y: 0, width: 1440, height: 900),
                       inset: 32, leftEnd: 620, rightStart: 820)
    let rect = edge.rect(.card(LevelHUD(.brightness, 0.4).activity))
    #expect(rect.height == HUDStyle.current.size.height + 32)
    #expect(rect.width == HUDStyle.current.size.width)
    #expect(rect.midX == 720)
    let ordinary = Activity(symbol: "play", title: "Test", detail: "", section: .now)
    #expect(edge.rect(.card(ordinary)).size == CGSize(width: 348, height: 96))
}

@Test func HUDFloatingGeometryFollowsVisibleDisplay() {
    let frame = CGRect(x: -1440, y: 85, width: 1440, height: 800)
    let size = HUDStyle.line.size
    let upper = HUDPosition.floating.rect(size: size, visible: frame)
    let lower = HUDPosition.bottom.rect(size: size, visible: frame)
    #expect(upper.midX == frame.midX)
    #expect(lower.midX == frame.midX)
    #expect(upper.maxY == frame.maxY - 12)
    #expect(lower.minY == frame.minY + 48)
    #expect(frame.contains(upper) && frame.contains(lower))
}
