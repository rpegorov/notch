import Testing
@testable import Notch

@Suite("BannerMirror")
@MainActor
struct BannerMirrorTests {
    @Test func prefersTitleAndBodyIdentifiers() {
        let text = BannerMirror.compose(entries: [
            (id: "body", value: "Текст сообщения"),
            (id: "title", value: "Заголовок")
        ])
        #expect(text?.title == "Заголовок")
        #expect(text?.detail == "Текст сообщения")
    }

    @Test func fallsBackToStaticTextOrder() {
        let text = BannerMirror.compose(entries: [
            (id: nil, value: "  Заголовок  "),
            (id: nil, value: "Подзаголовок"),
            (id: nil, value: "Текст")
        ])
        #expect(text?.title == "Заголовок")
        #expect(text?.detail == "Подзаголовок · Текст")
    }

    @Test func ignoresBlankText() {
        #expect(BannerMirror.compose(entries: [(id: "title", value: "   ")]) == nil)
        #expect(BannerMirror.compose(entries: []) == nil)
    }

    @Test func parsesBundleIdentifiersFromStackingIdentifiers() {
        #expect(
            BannerMirror.bundleIdentifier(fromStackingIdentifier: "bundleIdentifier:com.apple.ScriptEditor2")
                == "com.apple.ScriptEditor2"
        )
        #expect(
            BannerMirror.bundleIdentifier(fromStackingIdentifier: "com.tinyspeck.slackmacgap")
                == "com.tinyspeck.slackmacgap"
        )
        #expect(
            BannerMirror.bundleIdentifier(fromStackingIdentifier: "com.apple.MobileSMSiMessage;com.apple.MobileSMS")
                == "com.apple.MobileSMS"
        )
        #expect(
            BannerMirror.bundleIdentifier(fromStackingIdentifier: "notificationCenter:com.apple.Mail")
                == "com.apple.Mail"
        )
        #expect(BannerMirror.bundleIdentifier(fromStackingIdentifier: "   ") == nil)
        #expect(BannerMirror.bundleIdentifier(fromStackingIdentifier: "not a bundle") == nil)
    }
}
