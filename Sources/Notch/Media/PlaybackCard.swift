import SwiftUI

struct TrackIdentity: Hashable {
    let id: String
    let title: String
    let artist: String
    let key: String

    init(_ player: UnifiedPlayer) {
        id = player.id
        title = player.title
        artist = player.artist
        key = player.trackKey
    }
}

struct PlaybackCard: View {
    @AppStorage("style.notch") private var skin = Skin.ink
    @Environment(Hub.self) private var hub
    let player: UnifiedPlayer

    var body: some View {
        HStack(spacing: 12) {
            Button { hub.surface.open(.now) } label: {
                HStack(spacing: 12) {
                    Cover(player: player, artwork: hub.media.artwork(for: player), size: 42)
                    VStack(alignment: .leading, spacing: 3) {
                        Text(player.title).font(.headline)
                        Text(player.displayArtist).font(.caption).foregroundStyle(.secondary)
                        if player.duration > 0 {
                            ProgressView(value: MediaModel.clampSeek(player.position, duration: player.duration),
                                         total: player.duration).controlSize(.mini)
                        }
                    }.lineLimit(1).frame(maxWidth: .infinity, alignment: .leading)
                }.contentShape(Rectangle())
            }
            Button {
                Task { await hub.media.perform(.toggle, on: player, dispatch: hub.external.send) }
            } label: {
                Image(systemName: player.isPlaying ? "pause.fill" : "play.fill")
                    .frame(width: 34, height: 34).background(skin.accent, in: Circle()).foregroundStyle(skin.onAccent)
            }.accessibilityLabel(player.isPlaying ? "Пауза" : "Воспроизвести")
        }.buttonStyle(.plain)
    }
}

struct Cover: View {
    let player: UnifiedPlayer
    let artwork: NSImage?
    let size: CGFloat

    var body: some View {
        ZStack {
            LinearGradient(colors: [Color.accentColor.opacity(0.38), .indigo.opacity(0.24)],
                           startPoint: .topLeading, endPoint: .bottomTrailing)
            if let artwork {
                Image(nsImage: artwork).resizable().scaledToFill().frame(width: size, height: size)
            } else {
                Image(systemName: player.name == "IINA" ? "play.rectangle.fill" : player.source.symbol).font(.system(size: size * 0.42)).foregroundStyle(.tint)
            }
        }
        .frame(width: size, height: size)
        .clipShape(RoundedRectangle(cornerRadius: size * 0.19))
        .accessibilityHidden(true)
    }
}
