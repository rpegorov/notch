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
}
