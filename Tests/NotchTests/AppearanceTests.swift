import Foundation
import Testing
@testable import Notch

@Test func skinsAndShouldersCatalog() {
    #expect(Skin.featured == [.obsidian, .glass, .light])
    #expect(Skin.additional.count == 11)
    #expect(Skin.allCases.count == 14)

    #expect(MusicIndicator.line.shoulder == 36)
    #expect(MusicIndicator.ring.shoulder == 36)
    #expect(MusicIndicator.bar.shoulder == 36)
    #expect(MusicIndicator.islands.shoulder == 44)
    #expect(MusicIndicator.spectrum.shoulder == 54)
}

@Test func compactMusicFitsAroundCamera() {
    let edge = TopEdge(
        frame: CGRect(x: 100, y: 50, width: 1440, height: 900),
        inset: 32,
        leftEnd: 726,
        rightStart: 914
    )
    for skin in Skin.allCases {
        for style in MusicIndicator.allCases where style != .hidden {
            let indicator = style.resolved(for: skin)
            #expect(indicator != .automatic && indicator != .hidden)
            let compact = edge.rect(.idle, shoulder: indicator.shoulder)
            #expect(compact.minX + NotchShape.closedEarFillet + indicator.shoulder == 726)
            #expect(compact.maxX - NotchShape.closedEarFillet - indicator.shoulder == 914)
            #expect(compact.maxY == 950)
            #expect(compact.height == edge.inset)
            let mini = edge.rect(.mini, shoulder: indicator.shoulder)
            #expect(mini.width >= compact.width)
            #expect(mini.height == edge.inset + 124)
        }
    }
    #expect(edge.rect(.idle).width == 188)
    #expect(edge.rect(.idle).height == 32)
}

@Test @MainActor func musicResizeAndTransientMenus() {
    let surface = Surface()
    var changes = [Surface.Mode]()
    surface.change = { changes.append($0) }
    surface.musicShoulder = 48
    surface.musicShoulder = 48
    #expect(changes == [.idle])
    surface.open(.settings)
    surface.musicShoulder = 82
    #expect(changes == [.idle, .hub])
    for mode in [Surface.Mode.quick, .mini] {
        surface.transition(mode)
        surface.receive(.init(symbol: "music.note", title: "Music", detail: "", section: .now))
        #expect(surface.mode == mode)
        #expect(surface.history.pending.isEmpty)
    }
}
