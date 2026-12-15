import SwiftUI

struct MusicColumn: View {
    @Environment(Hub.self) private var hub
    @Environment(\.accessibilityReduceMotion) private var reduce
    let skin: Skin

    @State private var draftSeek: Double?

    var body: some View {
        let model = hub.media
        let external = hub.external.players
        let players = model.players(externalPlayers: external)
        let active = model.resolveActive(externalPlayers: external)
        let artwork = active.flatMap { model.artwork(for: $0) }

        VStack(alignment: .leading, spacing: 8) {
            sourceBar(model: model, players: players, active: active)

            if let active {
                trackRow(player: active, artwork: artwork)
                Spacer(minLength: 4)
                if active.duration > 0 {
                    TrackProgressBar(
                        player: active,
                        skin: skin,
                        draft: $draftSeek,
                        showTimestamps: true,
                        compact: true
                    ) { target in
                        send(.seek(target), to: active)
                    }
                }
                transportRow(for: active)
            } else {
                emptyState(model: model)
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background {
            ambientGlow(artwork: artwork)
        }
        .onChange(of: active.map(TrackIdentity.init)) {
            draftSeek = nil
        }
    }

    @ViewBuilder
    private func ambientGlow(artwork: NSImage?) -> some View {
        ZStack {
            if let artwork, !skin.isLight && skin != .ink {
                Image(nsImage: artwork)
                    .resizable()
                    .scaledToFill()
                    .blur(radius: 36)
                    .opacity(skin.usesNotchShell ? 0.22 : 0.26)
                    .mask(
                        RadialGradient(
                            colors: [.white, .white.opacity(0.35), .clear],
                            center: .topLeading,
                            startRadius: 6,
                            endRadius: 210
                        )
                    )
                    .accessibilityHidden(true)
            } else {
                RadialGradient(
                    colors: [skin.accent.opacity(0.15), .clear],
                    center: .topLeading,
                    startRadius: 4,
                    endRadius: 170
                )
            }
        }
    }

    private func sourceBar(
        model: MediaModel,
        players: [UnifiedPlayer],
        active: UnifiedPlayer?
    ) -> some View {
        HStack(spacing: 6) {
            if players.isEmpty {
                HStack(spacing: 5) {
                    Image(systemName: "music.note")
                        .font(.system(size: 10.5, weight: .semibold))
                        .foregroundStyle(skin.accent)
                    Text("Музыка")
                        .font(.system(size: 11, weight: .semibold))
                }
                .padding(.horizontal, 8)
                .frame(height: 22)
                .background(skin.subtleFill, in: Capsule())
            } else if players.count == 1, let only = players.first {
                HStack(spacing: 5) {
                    Image(systemName: only.source.symbol)
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(skin.accent)
                    Text(only.name)
                        .font(.system(size: 11, weight: .medium))
                        .lineLimit(1)
                }
                .padding(.horizontal, 8)
                .frame(height: 22)
                .background(skin.subtleFill, in: Capsule())
            } else if let active {
                Menu {
                    ForEach(players) { player in
                        Button {
                            if model.pinnedPlayerID != player.id {
                                model.togglePin(player)
                            }
                        } label: {
                            HStack {
                                Text(player.name)
                                if player.id == active.id {
                                    Image(systemName: "checkmark")
                                }
                            }
                        }
                    }
                    if model.pinnedPlayerID != nil {
                        Divider()
                        Button("Автовыбор источника") {
                            model.pinnedPlayerID = nil
                        }
                    }
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: active.source.symbol)
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundStyle(skin.accent)
                        Text(active.name)
                            .font(.system(size: 11, weight: .medium))
                            .lineLimit(1)
                        Image(systemName: "chevron.down")
                            .font(.system(size: 8.5, weight: .semibold))
                            .foregroundStyle(skin.mutedText)
                    }
                    .padding(.horizontal, 8)
                    .frame(height: 22)
                    .background(skin.subtleFill, in: Capsule())
                }
                .menuStyle(.borderlessButton)
                .fixedSize()
            }

            Spacer(minLength: 4)

            if let active {
                Button {
                    send(.open, to: active)
                } label: {
                    Image(systemName: "arrow.up.forward.app")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(skin.mutedText)
                        .frame(width: 22, height: 22)
                        .background(skin.subtleFill, in: Circle())
                        .contentShape(Circle())
                }
                .buttonStyle(.plain)
                .help("Открыть \(active.name)")
                .accessibilityLabel("Открыть \(active.name)")
            } else if !model.isOptedIn {
                Button("Подключить") {
                    model.enableAppleEvents()
                }
                .buttonStyle(.plain)
                .font(.system(size: 10.5, weight: .semibold))
                .foregroundStyle(skin.accent)
                .padding(.horizontal, 8)
                .frame(height: 22)
                .background(skin.accent.opacity(0.14), in: Capsule())
            }
        }
        .frame(height: 22)
    }

    private func trackRow(player: UnifiedPlayer, artwork: NSImage?) -> some View {
        HStack(spacing: 10) {
            Button {
                send(.open, to: player)
            } label: {
                Cover(player: player, artwork: artwork, size: 52)
                    .scaleEffect(player.isPlaying || reduce ? 1 : 0.94)
                    .animation(reduce ? nil : .snappy(duration: 0.22), value: player.isPlaying)
            }
            .buttonStyle(.plain)
            .help("Открыть \(player.name)")
            .accessibilityLabel("Открыть \(player.name)")

            VStack(alignment: .leading, spacing: 3) {
                Text(player.hasTrack ? player.title : player.name)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(skin.text)
                    .lineLimit(1)
                    .help(player.title)

                Text(player.displayArtist)
                    .font(.system(size: 11))
                    .foregroundStyle(skin.mutedText)
                    .lineLimit(1)

                if player.isPlaying {
                    MusicMiniWave(color: skin.accent)
                } else {
                    Text("Пауза")
                        .font(.system(size: 10, weight: .medium))
                        .foregroundStyle(skin.mutedText)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func transportRow(for player: UnifiedPlayer) -> some View {
        HStack(spacing: 20) {
            Spacer(minLength: 0)
            transportButton("Предыдущий трек", symbol: "backward.fill") {
                send(.previous, to: player)
            }

            Button {
                send(.toggle, to: player)
            } label: {
                Image(systemName: player.isPlaying ? "pause.fill" : "play.fill")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(skin.onAccent)
                    .frame(width: 34, height: 34)
                    .background(skin.accent, in: Circle())
                    .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .help(player.isPlaying ? "Пауза" : "Воспроизвести")
            .accessibilityLabel(player.isPlaying ? "Пауза" : "Воспроизвести")

            transportButton("Следующий трек", symbol: "forward.fill") {
                send(.next, to: player)
            }
            Spacer(minLength: 0)
        }
        .frame(height: 34)
    }

    private func transportButton(
        _ label: String,
        symbol: String,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 13.5, weight: .medium))
                .foregroundStyle(skin.text.opacity(0.86))
                .frame(width: 28, height: 28)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(label)
        .accessibilityLabel(label)
    }

    private func emptyState(model: MediaModel) -> some View {
        VStack(spacing: 8) {
            Spacer(minLength: 0)
            Image(systemName: model.isOptedIn ? "music.note" : "lock.shield")
                .font(.system(size: 22))
                .foregroundStyle(model.isOptedIn ? skin.mutedText.opacity(0.8) : skin.accent)
            Text(model.isOptedIn ? "Ничего не играет" : "Управление плеерами")
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(skin.text)
            Text(
                model.isOptedIn
                    ? "Запустите Spotify, Apple Music или IINA."
                    : "Подключите Spotify и Apple Music."
            )
            .font(.system(size: 10.5))
            .foregroundStyle(skin.mutedText)
            .multilineTextAlignment(.center)
            .lineLimit(2)

            if !model.isOptedIn {
                Button("Подключить") {
                    model.enableAppleEvents()
                }
                .buttonStyle(.borderedProminent)
                .tint(skin.accent)
                .controlSize(.mini)
            }
            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func send(_ control: MediaControl, to player: UnifiedPlayer) {
        let model = hub.media
        let dispatch = hub.external.send
        Task { await model.perform(control, on: player, dispatch: dispatch) }
    }
}

private struct MusicMiniWave: View {
    @Environment(\.accessibilityReduceMotion) private var reduce
    let color: Color
    @State private var phase = 0.0

    var body: some View {
        HStack(spacing: 2) {
            ForEach(0..<4, id: \.self) { index in
                Capsule()
                    .fill(color)
                    .frame(width: 2, height: 3 + 7 * abs(sin(phase + Double(index) * 1.35)))
            }
        }
        .frame(height: 11, alignment: .center)
        .accessibilityHidden(true)
        .task(id: reduce) {
            guard !reduce else { return }
            while !Task.isCancelled {
                do { try await Task.sleep(for: .milliseconds(120)) }
                catch { return }
                phase = (phase + 0.6).truncatingRemainder(dividingBy: 2 * .pi)
            }
        }
    }
}
