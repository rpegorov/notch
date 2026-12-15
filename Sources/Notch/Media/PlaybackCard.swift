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
    @AppStorage("style.notch") private var skin = Skin.obsidian
    @Environment(Hub.self) private var hub
    @State private var draft: Double?
    let player: UnifiedPlayer

    var body: some View {
        HStack(spacing: 12) {
            Button {
                Task { await hub.media.perform(.open, on: player, dispatch: hub.external.send) }
            } label: {
                Cover(player: player, artwork: hub.media.artwork(for: player), size: 42)
            }
            .help("Открыть \(player.name)")
            .accessibilityLabel("Открыть \(player.name)")
            VStack(alignment: .leading, spacing: 3) {
                Button { hub.surface.open(.now) } label: {
                    VStack(alignment: .leading, spacing: 1) {
                        Text(player.title).font(.headline)
                        Text(player.displayArtist).font(.caption).foregroundStyle(.secondary)
                    }
                    .lineLimit(1)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .contentShape(Rectangle())
                }
                if player.duration > 0 {
                    TrackProgressBar(
                        player: player,
                        skin: skin,
                        draft: $draft,
                        showTimestamps: false,
                        compact: true
                    ) { seconds in
                        Task { await hub.media.perform(.seek(seconds), on: player, dispatch: hub.external.send) }
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            Button {
                Task { await hub.media.perform(.toggle, on: player, dispatch: hub.external.send) }
            } label: {
                Image(systemName: player.isPlaying ? "pause.fill" : "play.fill")
                    .frame(width: 34, height: 34)
                    .background(skin.accent, in: Circle())
                    .foregroundStyle(skin.onAccent)
            }.accessibilityLabel(player.isPlaying ? "Пауза" : "Воспроизвести")
        }
        .buttonStyle(.plain)
        .onChange(of: TrackIdentity(player)) { draft = nil }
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
