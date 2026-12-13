import Foundation
import Testing
@testable import Notch

@Test func respectsCameraAndNegativeDisplayOrigins() {
    let edge = TopEdge(frame: CGRect(x: -1440, y: 40, width: 1440, height: 900),
                       inset: 32, leftEnd: -820, rightStart: -610)
    #expect(edge.rect(.idle).width == 210)
    #expect(edge.rect(.hub).midX == -715)
    #expect(edge.rect(.hub).maxY == 940)
    #expect(edge.rect(.drop).maxY == 940)
}
@Test func displayWithoutCamera() {
    let edge = TopEdge(frame: CGRect(x: 0, y: 0, width: 1920, height: 1080),
                       inset: 0, leftEnd: nil, rightStart: nil)
    #expect(edge.rect(.idle).height == 5)
    #expect(edge.rect(.hub).midX == 960)
}
