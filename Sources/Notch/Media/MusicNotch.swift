import SwiftUI

struct MusicNotch: View {
    @Environment(Hub.self) private var hub
    let player: UnifiedPlayer
    let skin: Skin
    let indicator: MusicIndicator
    let gap: CGFloat

    private var progress: Double {
        player.duration > 0 ? MediaModel.clampSeek(player.position, duration: player.duration) / player.duration : 0
    }

    var body: some View {
        HStack(spacing: 0) {
            Button {
                hub.surface.transition(hub.surface.mode == .mini ? .idle : .mini)
            } label: {
                HStack(spacing: 3) {
                    let ring = indicator == .ring
                    Cover(player: player, artwork: hub.media.artwork(for: player), size: ring ? 20 : 23)
                        .clipShape(RoundedRectangle(cornerRadius: ring ? 10 : 5))
                        .overlay {
                            if ring && player.duration > 0 {
                                Circle().trim(from: 0, to: progress).stroke(skin.accent, lineWidth: 2)
                                    .rotationEffect(.degrees(-90)).padding(-2)
                            }
                        }
                    if indicator == .spectrum && player.duration > 0 { elapsed }
                }.shoulder(indicator, skin)
            }.accessibilityLabel("Мини-плеер, \(player.title)")
            Color.black.frame(width: gap).contentShape(Rectangle())
                .onTapGesture { hub.surface.open(.now) }
                .accessibilityLabel("Открыть Hub")
            Button {
                Task { await hub.media.perform(.toggle, on: player, dispatch: hub.external.send) }
            } label: {
                Group {
                    if !player.isPlaying {
                        Image(systemName: "play.fill")
                    } else if indicator == .ring && player.duration > 0 {
                        elapsed
                    } else {
                        PlaybackWave(count: indicator == .spectrum ? 18 : 7)
                            .foregroundStyle(skin == .neon ? skin.highlight : skin.accent)
                    }
                }.shoulder(indicator, skin)
            }.accessibilityLabel(player.isPlaying ? "Пауза" : "Воспроизвести")
        }
        .buttonStyle(.plain)
        .styled(skin)
        .background { if indicator != .islands { skin.fill } }
        .clipShape(UnevenRoundedRectangle(bottomLeadingRadius: min(17, skin.radius), bottomTrailingRadius: min(17, skin.radius)))
        .overlay(alignment: .bottom) {
            if player.duration > 0 && indicator != .ring {
                Capsule().fill(.white.opacity(0.25)).frame(width: gap, height: 3)
                    .overlay(alignment: .leading) {
                        Capsule().fill(skin.light ? .white : skin.accent).frame(width: gap * progress)
                    }.allowsHitTesting(false)
            }
        }
    }

    private var elapsed: some View {
        Text(MediaModel.timeText(player.position)).font(.caption2.monospacedDigit()).lineLimit(1).minimumScaleFactor(0.7)
    }
}

private extension View {
    func shoulder(_ indicator: MusicIndicator, _ skin: Skin) -> some View {
        self.frame(width: indicator.shoulder).frame(maxHeight: .infinity)
            .background {
                if indicator == .islands { Capsule().fill(skin.fill).padding(3) }
            }.contentShape(Rectangle())
    }
}

/// A playback indicator, not a microphone or system audio meter.
private struct PlaybackWave: View {
    @Environment(\.accessibilityReduceMotion) private var reduce
    let count: Int
    @State private var phase = 0.0

    var body: some View {
        HStack(spacing: 1.6) {
            ForEach(0..<count, id: \.self) { i in
                Capsule().frame(width: 2, height: 4 + 15 * abs(sin(phase + Double(i) * 1.4)))
            }
        }
        .accessibilityHidden(true)
        .task(id: reduce) {
            // A display-linked timeline can keep a hidden NSHostingView in a layout loop.
            guard !reduce else { return }
            while !Task.isCancelled {
                do { try await Task.sleep(for: .milliseconds(100)) }
                catch { return }
                phase = (phase + 0.6).truncatingRemainder(dividingBy: 2 * .pi)
            }
        }
    }
}

struct MiniPlayer: View {
    @Environment(Hub.self) private var hub
    @State private var draft: Double?
    let player: UnifiedPlayer
    let skin: Skin

    var body: some View {
        VStack(spacing: 8) {
            HStack {
                Cover(player: player, artwork: hub.media.artwork(for: player), size: 44)
                VStack(alignment: .leading) {
                    Text(player.title).font(.headline)
                    Text(player.displayArtist).foregroundStyle(.secondary)
                }.lineLimit(1)
                Spacer()
                Button("Hub ›") { hub.surface.open(.now) }
                Button("Закрыть", systemImage: "xmark") { hub.surface.dismiss() }.labelStyle(.iconOnly)
            }
            if player.duration > 0 {
                HStack {
                    Text(MediaModel.timeText(draft ?? player.position))
                    WaveSeek(player: player, skin: skin, draft: $draft) { send(.seek($0)) }
                    Text(MediaModel.timeText(player.duration))
                }.font(.caption.monospacedDigit())
            }
            HStack(spacing: 25) {
                command("Предыдущий", "backward.fill", .previous)
                command(player.isPlaying ? "Пауза" : "Воспроизвести", player.isPlaying ? "pause.fill" : "play.fill", .toggle)
                    .foregroundStyle(skin.onAccent).background(skin.accent, in: Circle())
                command("Следующий", "forward.fill", .next)
            }
        }.buttonStyle(.plain).padding(.horizontal, 18).frame(maxHeight: .infinity)
    }

    private func command(_ title: String, _ symbol: String, _ control: MediaControl) -> some View {
        Button { send(control) } label: {
            Image(systemName: symbol).font(.title3).frame(width: 34, height: 34).contentShape(Rectangle())
        }.accessibilityLabel(title)
    }

    private func send(_ command: MediaControl) {
        Task { await hub.media.perform(command, on: player, dispatch: hub.external.send) }
    }
}
