import Foundation
#if canImport(Sparkle)
import Sparkle
#endif

@MainActor final class Updates {
    #if canImport(Sparkle)
    private var controller: SPUStandardUpdaterController?
    #endif
    var available: Bool {
        #if canImport(Sparkle)
        controller != nil
        #else
        false
        #endif
    }

    func start() {
        #if canImport(Sparkle)
        guard let info = Bundle.main.infoDictionary,
              let url = info["SUFeedURL"] as? String, URL(string: url)?.scheme == "https",
              let key = info["SUPublicEDKey"] as? String, Data(base64Encoded: key)?.count == 32 else { return }
        controller = SPUStandardUpdaterController(startingUpdater: true, updaterDelegate: nil, userDriverDelegate: nil)
        #endif
    }

    func check() {
        #if canImport(Sparkle)
        controller?.checkForUpdates(nil)
        #endif
    }
}
