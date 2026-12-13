import AppKit
import SwiftUI

struct MediaView: View {
    @Environment(Hub.self) private var hub
    @State private var draftSeek: Double?

    var body: some View {
        let model = hub.media
        let external = hub.external.players
        let players = model.players(externalPlayers: external)
        let active = model.resolveActive(externalPlayers: external)

        VStack(alignment: .leading, spacing: 10) {
            if !model.isOptedIn && players.isEmpty {
                MediaOptInRow { model.enableAppleEvents() }
            }

            if !players.isEmpty {
                MediaSourceStrip(
                    players: players,
                    activeID: active?.id,
                    pinnedID: model.pinnedPlayerID
                ) { player in
                    model.togglePin(player)
                }
            }

            if let active {
                MediaNowPlaying(
                    player: active,
                    artwork: model.artwork(for: active),
                    draftSeek: $draftSeek
                ) { control in
                    send(control, to: active)
                }
            } else if model.isOptedIn {
                MediaEmptyState(hasPlayers: !players.isEmpty)
            }

            if let hint = model.automationHint {
                MediaAutomationNotice(
                    hint: hint,
                    openSettings: { model.openAutomationSettings() },
                    retry: { model.retryAutomation() }
                )
            } else if let status = model.statusMessage {
                Text(status)
                    .font(.caption)
                    .foregroundStyle(.orange)
                    .lineLimit(2)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .onChange(of: active.map(TrackIdentity.init)) { draftSeek = nil }
    }

    private func send(_ control: MediaControl, to player: UnifiedPlayer) {
        let model = hub.media
        let dispatch = hub.external.send
        Task { await model.perform(control, on: player, dispatch: dispatch) }
    }
}

private struct MediaOptInRow: View {
    @AppStorage("style.hub") private var skin = Skin.ink
    let enable: () -> Void

    var body: some View {
        HStack(alignment: .center, spacing: 10) {
            Image(systemName: "lock.shield")
                .font(.title3)
                .foregroundStyle(skin.accent)
                .frame(width: 28)

            VStack(alignment: .leading, spacing: 2) {
                Text("Управление Spotify и Apple Music")
                    .font(.callout.weight(.semibold))
                Text("Запустите плеер и разрешите управление в macOS.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            Spacer(minLength: 8)

            Button("Подключить", action: enable)
                .buttonStyle(.borderedProminent)
                .tint(skin.accent)
                .controlSize(.small)
        }
    }
}

private struct MediaSourceStrip: View {
    @AppStorage("style.hub") private var skin = Skin.ink
    let players: [UnifiedPlayer]
    let activeID: String?
    let pinnedID: String?
    let togglePin: (UnifiedPlayer) -> Void

    var body: some View {
        ScrollView(.horizontal) {
            HStack(spacing: 6) {
                ForEach(players) { player in
                    Button {
                        togglePin(player)
                    } label: {
                        HStack(spacing: 5) {
                            Image(systemName: player.isPlaying ? "waveform" : player.source.symbol)
                                .font(.caption2)
                                .foregroundStyle(player.isPlaying ? skin.accent : skin.text.opacity(0.55))
                            Text(player.name)
                                .font(.caption)
                                .lineLimit(1)
                            Image(systemName: pinnedID == player.id ? "pin.fill" : "pin")
                                .font(.caption2)
                                .foregroundStyle(pinnedID == player.id ? skin.accent : skin.text.opacity(0.35))
                        }
                        .padding(.horizontal, 9)
                        .frame(height: 26)
                        .background(
                            player.id == activeID ? skin.accent.opacity(0.16) : skin.text.opacity(0.06),
                            in: Capsule()
                        )
                        .foregroundStyle(player.id == activeID ? skin.text : skin.text.opacity(0.72))
                    }
                    .buttonStyle(.plain)
                    .help(pinnedID == player.id ? "Открепить источник" : "Закрепить источник")
                    .accessibilityLabel(
                        "\(player.name), \(pinnedID == player.id ? "закреплён" : "не закреплён")"
                    )
                }
            }
        }
        .scrollIndicators(.never)
    }
}

private struct MediaNowPlaying: View {
    @AppStorage("style.hub") private var skin = Skin.ink
    let player: UnifiedPlayer
    let artwork: NSImage?
    @Binding var draftSeek: Double?
    let control: (MediaControl) -> Void

    @Environment(\.accessibilityReduceMotion) private var reduce

    @ViewBuilder private var album: some View {
        if skin == .vinyl {
            ZStack {
                Circle().fill(.black)
                ForEach(0..<6, id: \.self) { i in
                    Circle().stroke(.white.opacity(0.15), lineWidth: 1).padding(CGFloat(i * 4))
                }
                Cover(player: player, artwork: artwork, size: 54).clipShape(Circle())
            }.frame(width: 108, height: 108)
        } else {
            let size: CGFloat = switch skin {
            case .ink: 54
            case .paper, .sun: 94
            case .player: 114
            default: 74
            }
            Cover(player: player, artwork: artwork, size: size)
                .saturation(skin == .paper ? 0 : 1)
                .clipShape(UnevenRoundedRectangle(topLeadingRadius: skin == .sun ? size / 2 : 0,
                                                  topTrailingRadius: skin == .sun ? size / 2 : 0))
                .rotationEffect(.degrees(skin == .pop ? -6 : 0))
                .shadow(color: skin == .neon ? skin.highlight.opacity(0.55) : .clear, radius: 9)
        }
    }

    private var sliderMaximum: Double { max(player.duration, 0.001) }

    private var displayedPosition: Double {
        MediaModel.clampSeek(draftSeek ?? player.position, duration: player.duration)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 14) {
                album
                    .scaleEffect(player.isPlaying || reduce ? 1 : 0.9)
                    .animation(reduce ? nil : .snappy(duration: 0.24), value: player.isPlaying)
                VStack(alignment: .leading, spacing: 4) {
                    Label(player.isPlaying ? "Играет" : "Пауза", systemImage: player.isPlaying ? "waveform" : "pause.fill")
                        .font(.caption.weight(.medium)).foregroundStyle(skin.accent)
                    Text(player.hasTrack ? player.title : player.name).font(skin == .pop ? .title.bold() : .title3.bold()).italic(skin == .paper)
                        .help(player.title)
                    Text(player.displayArtist).foregroundStyle(.secondary)
                }
                .lineLimit(1)
                .frame(maxWidth: .infinity, alignment: .leading)
                if player.externalID == nil {
                    transportButton("arrow.up.forward.app", label: "Открыть плеер") { control(.open) }
                }
            }
            .id(TrackIdentity(player))
            .transition(.opacity)

            if player.duration > 0 {
                VStack(spacing: 2) {
                    Slider(
                        value: Binding(
                            get: { min(max(displayedPosition, 0), sliderMaximum) },
                            set: { draftSeek = $0 }
                        ),
                        in: 0...sliderMaximum
                    ) { editing in
                        guard !editing, let target = draftSeek else { return }
                        draftSeek = nil
                        control(.seek(target))
                    }
                    .tint(skin.accent)

                    HStack {
                        Text(MediaModel.timeText(displayedPosition))
                        Spacer()
                        Text(MediaModel.timeText(player.duration))
                    }
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(.secondary)
                }
            }

            HStack(spacing: 26) {
                Spacer(minLength: 0)
                transportButton("backward.fill", label: "Предыдущий трек") {
                    control(.previous)
                }

                Button {
                    control(.toggle)
                } label: {
                    Image(systemName: player.isPlaying ? "pause.fill" : "play.fill")
                        .font(.system(size: 17, weight: .semibold))
                        .foregroundStyle(skin.onAccent)
                        .frame(width: 42, height: 42)
                        .background(skin.accent, in: Circle())
                }
                .buttonStyle(.plain)
                .help(player.isPlaying ? "Пауза" : "Воспроизвести")
                .accessibilityLabel(player.isPlaying ? "Пауза" : "Воспроизвести")

                transportButton("forward.fill", label: "Следующий трек") {
                    control(.next)
                }

                Spacer(minLength: 0)
            }
        }
        .padding(14)
        .background {
            ZStack {
                skin.text.opacity(0.055)
                if let artwork, !skin.light && skin != .ink {
                    Image(nsImage: artwork).resizable().scaledToFill()
                        .blur(radius: 32).opacity(0.25).accessibilityHidden(true)
                } else {
                    LinearGradient(colors: [skin.accent.opacity(0.13), .clear], startPoint: .topLeading, endPoint: .bottomTrailing)
                }
            }.clipShape(RoundedRectangle(cornerRadius: min(skin.radius, 18)))
        }
        .animation(reduce ? nil : .easeOut(duration: 0.22), value: TrackIdentity(player))
    }

    private func transportButton(
        _ symbol: String,
        label: String,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 15, weight: .medium))
                .frame(width: 30, height: 30)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .foregroundStyle(skin.text.opacity(0.85))
        .help(label)
        .accessibilityLabel(label)
    }
}

private struct MediaEmptyState: View {
    let hasPlayers: Bool

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: hasPlayers ? "pause.circle" : "music.note")
                .font(.title2)
                .foregroundStyle(.tertiary)
                .frame(width: 32)

            VStack(alignment: .leading, spacing: 2) {
                Text(hasPlayers ? "Сейчас ничего не играет" : "Плееры не запущены")
                    .font(.callout.weight(.medium))
                Text(
                    hasPlayers
                        ? "Нажмите воспроизведение в плеере или выберите источник."
                        : "Запустите Spotify, Apple Music или включите музыку в браузере."
                )
                .font(.caption)
                .foregroundStyle(.secondary)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.vertical, 4)
    }
}

private struct MediaAutomationNotice: View {
    let hint: String
    let openSettings: () -> Void
    let retry: () -> Void

    var body: some View {
        HStack(alignment: .top, spacing: 8) {
            Image(systemName: "lock.fill")
                .font(.caption)
                .foregroundStyle(.orange)
                .padding(.top, 1)

            Text(hint)
                .font(.caption)
                .foregroundStyle(.orange)
                .fixedSize(horizontal: false, vertical: true)
                .layoutPriority(1)

            Spacer(minLength: 4)

            VStack(alignment: .trailing, spacing: 4) {
                Button("Настройки", action: openSettings)
                    .controlSize(.small)
                Button("Проверить", action: retry)
                    .controlSize(.small)
            }
        }
    }
}
