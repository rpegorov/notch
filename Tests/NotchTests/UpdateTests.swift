import Foundation
import Testing
@testable import Notch

@Test func updateChannelRequiresTLSAndAnEd25519Key() {
    let key = Data(repeating: 73, count: 32).base64EncodedString()
    let feed = "https://github.com/example/repo/releases/latest/download/appcast.xml"
    func channel(_ url: String, _ publicKey: String) -> ReleaseChannel? {
        ReleaseChannel(info: ["SUFeedURL": url, "SUPublicEDKey": publicKey])
    }
    #expect(channel(feed, key)?.feed.absoluteString == feed)
    #expect(channel("http://example.org/feed", key) == nil)
    #expect(channel("https://name:pwd@example.org/feed", key) == nil)
    #expect(channel("https:///no-host", key) == nil)
    #expect(channel(feed, "") == nil)
    #expect(channel(feed, "not a key") == nil)
    #expect(channel(feed, Data(repeating: 1, count: 31).base64EncodedString()) == nil)
}

@Test @MainActor func developmentBuildHasNoActiveUpdater() {
    let updates = Updates()
    updates.start()
    #expect(!updates.available)
    #expect(!updates.canCheck)
    updates.setChecks(true)
    updates.setDownloads(true)
    #expect(!updates.checks)
    #expect(!updates.downloads)
}
