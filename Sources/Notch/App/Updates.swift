import SwiftUI
#if canImport(Sparkle)
import Sparkle
#endif

struct ReleaseChannel {
    let feed: URL
    let publicKey: Data

    init?(info: [String: Any]) {
        guard let raw = info["SUFeedURL"] as? String, let feed = URL(string: raw), feed.scheme == "https",
              feed.host?.isEmpty == false, feed.user == nil, feed.password == nil,
              let key = info["SUPublicEDKey"] as? String, let bytes = Data(base64Encoded: key), bytes.count == 32
        else { return nil }
        self.feed = feed
        publicKey = bytes
    }
}

@MainActor @Observable final class Updates: NSObject {
    let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "dev"
    private(set) var available = false
    private(set) var canCheck = false
    private(set) var lastCheck: Date?
    private(set) var checks = false
    private(set) var downloads = false
    private(set) var inspectResult: String?
    private(set) var outcome: String?
    private var inspecting = false
    private var loadedBuild: String?
    #if canImport(Sparkle)
    @ObservationIgnored private var controller: SPUStandardUpdaterController?
    @ObservationIgnored private var observation: NSKeyValueObservation?
    #endif

    func start() {
        #if canImport(Sparkle)
        guard controller == nil, ReleaseChannel(info: Bundle.main.infoDictionary ?? [:]) != nil else { return }
        let driver = SPUStandardUpdaterController(startingUpdater: false, updaterDelegate: self, userDriverDelegate: nil)
        do {
            try driver.updater.start()
        } catch {
            inspectResult = error.localizedDescription
            return
        }
        controller = driver
        available = true
        observation = driver.updater.observe(\.canCheckForUpdates, options: [.new]) { [weak self] _, _ in
            Task { @MainActor in self?.refresh() }
        }
        refresh()
        #endif
    }

    func refresh() {
        #if canImport(Sparkle)
        guard let updater = controller?.updater else { return }
        checks = updater.automaticallyChecksForUpdates
        downloads = updater.automaticallyDownloadsUpdates
        lastCheck = updater.lastUpdateCheckDate
        canCheck = updater.canCheckForUpdates
        #endif
    }

    func setChecks(_ value: Bool) {
        #if canImport(Sparkle)
        controller?.updater.automaticallyChecksForUpdates = value
        refresh()
        #endif
    }

    func setDownloads(_ value: Bool) {
        #if canImport(Sparkle)
        guard checks else { return }
        controller?.updater.automaticallyDownloadsUpdates = value
        refresh()
        #endif
    }

    func check() {
        #if canImport(Sparkle)
        guard canCheck, let controller else { return }
        outcome = nil
        NSApp.activate()
        controller.checkForUpdates(nil)
        #endif
    }

    func inspect() {
        #if canImport(Sparkle)
        inspecting = true
        controller?.updater.checkForUpdateInformation()
        #endif
    }
}

#if canImport(Sparkle)
extension Updates: SPUUpdaterDelegate {
    func updater(_ updater: SPUUpdater, didFinishLoading appcast: SUAppcast) {
        guard inspecting, let item = appcast.items.first else { return }
        loadedBuild = item.versionString
        print("Signed appcast loaded, latest build", item.versionString)
    }
    func updater(_ updater: SPUUpdater, didFindValidUpdate item: SUAppcastItem) {
        if inspecting { inspectResult = "Verified newer release: " + item.displayVersionString }
        else { outcome = "Доступна версия " + item.displayVersionString }
    }
    func updaterDidNotFindUpdate(_ updater: SPUUpdater, error: Error) {
        guard inspecting else {
            outcome = "Новых обновлений нет"
            return
        }
        guard let loadedBuild, loadedBuild == Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String else {
            inspectResult = "No matching release in the signed feed"
            return
        }
        inspectResult = "Verified current release: " + version
    }
    func updater(_ updater: SPUUpdater, didAbortWithError error: Error) {
        if inspecting && inspectResult == nil { inspectResult = error.localizedDescription }
        if !inspecting && outcome == nil { outcome = error.localizedDescription }
    }
}
#endif

struct UpdateSettings: View {
    @Environment(Hub.self) private var hub
    let updates: Updates
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Label("Notch " + updates.version, systemImage: "arrow.triangle.2.circlepath").font(.headline)
                Spacer()
                if updates.available {
                    Button("Проверить обновления") {
                        hub.surface.dismiss()
                        updates.check()
                    }.disabled(!updates.canCheck)
                }
            }
            if updates.available {
                if let outcome = updates.outcome {
                    Text(outcome).font(.caption).foregroundStyle(.secondary)
                }
                Toggle("Проверять ежедневно", isOn: .init(get: { updates.checks }, set: updates.setChecks))
                Toggle("Загружать автоматически", isOn: .init(get: { updates.downloads }, set: updates.setDownloads))
                    .disabled(!updates.checks)
                if let date = updates.lastCheck {
                    Text("Последняя проверка · " + date.formatted(date: .abbreviated, time: .shortened))
                        .font(.caption).foregroundStyle(.secondary)
                }
            } else {
                Text("Канал обновлений не подключён").font(.caption).foregroundStyle(.secondary)
            }
        }.onAppear { updates.refresh() }
    }
}
