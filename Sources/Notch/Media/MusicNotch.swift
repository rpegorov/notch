import SwiftUI

struct MusicNotch: View {
    @Environment(Hub.self) private var hub
    @Environment(\.accessibilityReduceMotion) private var reduce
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
                leftEar
                    .shoulder(indicator, skin)
            }
            .accessibilityLabel("Мини-плеер, \(player.title)")

            Color.black
                .frame(width: gap)
                .overlay(alignment: .bottom) {
                    if indicator == .bar, player.duration > 0 {
                        GeometryReader { proxy in
                            let barWidth = max(0, proxy.size.width - 16)
                            ZStack(alignment: .leading) {
                                Capsule()
                                    .fill(Color.white.opacity(0.22))
                                    .frame(width: barWidth, height: 2)
                                Capsule()
                                    .fill(skin.accent)
                                    .frame(width: barWidth * progress, height: 2)
                            }
                            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
                            .padding(.bottom, 2)
                        }
                        .allowsHitTesting(false)
                    }
                }
                .contentShape(Rectangle())
                .onTapGesture { hub.surface.open(.now) }
                .accessibilityLabel("Открыть Hub")

            Button {
                Task { await hub.media.perform(.toggle, on: player, dispatch: hub.external.send) }
            } label: {
                rightEar
                    .shoulder(indicator, skin)
            }
            .accessibilityLabel(player.isPlaying ? "Пауза" : "Воспроизвести")
        }
        .buttonStyle(.plain)
        .styled(skin)
        .background {
            if indicator != .islands {
                ZStack {
                    if skin.isGlass || skin.isLightModern {
                        Rectangle().fill(.ultraThinMaterial)
                    }
                    Rectangle().fill(skin.fill)
                }
            }
        }
        .clipShape(
            UnevenRoundedRectangle(
                bottomLeadingRadius: min(17, skin.radius),
                bottomTrailingRadius: min(17, skin.radius)
            )
        )
    }

    @ViewBuilder private var leftEar: some View {
        HStack(spacing: 3) {
            if indicator == .ring {
                Cover(player: player, artwork: hub.media.artwork(for: player), size: 16)
                    .clipShape(Circle())
                    .padding(3)
                    .frame(width: 22, height: 22)
                    .overlay {
                        Circle().stroke(skin.text.opacity(0.16), lineWidth: 2)
                        if player.duration > 0 {
                            Circle()
                                .trim(from: 0, to: progress)
                                .stroke(skin.accent, style: StrokeStyle(lineWidth: 2, lineCap: .round))
                                .rotationEffect(.degrees(-90))
                        }
                    }
                    .scaleEffect(player.isPlaying || reduce ? 1 : 0.9)
                    .animation(reduce ? nil : .snappy(duration: 0.22), value: player.isPlaying)
            } else {
                Cover(player: player, artwork: hub.media.artwork(for: player), size: 20)
                    .clipShape(RoundedRectangle(cornerRadius: 5))
                    .scaleEffect(player.isPlaying || reduce ? 1 : 0.9)
                    .animation(reduce ? nil : .snappy(duration: 0.22), value: player.isPlaying)
                if indicator == .spectrum && player.duration > 0 {
                    elapsed
                }
            }
        }
        .padding(.horizontal, 3)
    }

    @ViewBuilder private var rightEar: some View {
        if !player.isPlaying {
            Image(systemName: "play.fill")
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(skin.text.opacity(0.85))
        } else {
            let isSpectrum = indicator == .spectrum
            PlaybackWave(count: isSpectrum ? 7 : 4, maxAmplitude: isSpectrum ? 8 : 7.5)
                .foregroundStyle((skin == .neon ? skin.highlight : skin.accent).opacity(0.92))
        }
    }

    private var elapsed: some View {
        Text(MediaModel.timeText(player.position))
            .font(.system(size: 10).monospacedDigit())
            .lineLimit(1)
            .minimumScaleFactor(0.65)
    }
}

private extension View {
    func shoulder(_ indicator: MusicIndicator, _ skin: Skin) -> some View {
        self.frame(width: indicator.shoulder)
            .frame(maxHeight: .infinity)
            .background {
                if indicator == .islands {
                    Capsule().fill(skin.fill).padding(3)
                }
            }
            .contentShape(Rectangle())
    }
}

/// A playback indicator, not a microphone or system audio meter.
private struct PlaybackWave: View {
    @Environment(\.accessibilityReduceMotion) private var reduce
    let count: Int
    let maxAmplitude: CGFloat
    @State private var phase = 0.0

    var body: some View {
        HStack(spacing: 2) {
            ForEach(0..<count, id: \.self) { i in
                let step = count > 4 ? 1.15 : 1.4
                Capsule()
                    .frame(width: 2, height: 3 + maxAmplitude * abs(sin(phase + Double(i) * step)))
            }
        }
        .frame(height: 12, alignment: .center)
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
        VStack(spacing: 6) {
            HStack(spacing: 10) {
                Button {
                    send(.open)
                } label: {
                    Cover(player: player, artwork: hub.media.artwork(for: player), size: 40)
                }
                .accessibilityLabel("Открыть \(player.name)")
                .help("Открыть \(player.name)")
                VStack(alignment: .leading, spacing: 2) {
                    Text(player.title).font(.headline)
                    Text(player.displayArtist).font(.subheadline).foregroundStyle(skin.mutedText)
                }.lineLimit(1)
                Spacer(minLength: 4)
                Button("Открыть", systemImage: "arrow.up.forward.app") { send(.open) }
                    .labelStyle(.iconOnly)
                    .foregroundStyle(skin.mutedText)
                    .frame(width: 24, height: 24)
                    .contentShape(Rectangle())
                    .help("Открыть \(player.name)")
                    .accessibilityLabel("Открыть \(player.name)")
                Button("Hub ›") { hub.surface.open(.now) }
                    .font(.caption.weight(.medium))
                    .foregroundStyle(skin.accent)
                Button("Закрыть", systemImage: "xmark") { hub.surface.dismiss() }
                    .labelStyle(.iconOnly)
                    .foregroundStyle(skin.mutedText)
                    .frame(width: 24, height: 24)
                    .contentShape(Rectangle())
            }

            if player.duration > 0 {
                TrackProgressBar(player: player, skin: skin, draft: $draft, compact: true) { send(.seek($0)) }
            }

            HStack(spacing: 26) {
                command("Предыдущий", "backward.fill", .previous)
                Button { send(.toggle) } label: {
                    Image(systemName: player.isPlaying ? "pause.fill" : "play.fill")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(skin.onAccent)
                        .frame(width: 34, height: 34)
                        .background(skin.accent, in: Circle())
                }
                .accessibilityLabel(player.isPlaying ? "Пауза" : "Воспроизвести")
                command("Следующий", "forward.fill", .next)
            }
        }
        .buttonStyle(.plain)
        .padding(.horizontal, 18)
        .padding(.vertical, 6)
        .frame(maxHeight: .infinity)
        .onChange(of: TrackIdentity(player)) { draft = nil }
    }

    private func command(_ title: String, _ symbol: String, _ control: MediaControl) -> some View {
        Button { send(control) } label: {
            Image(systemName: symbol)
                .font(.system(size: 15, weight: .medium))
                .foregroundStyle(skin.text.opacity(0.9))
                .frame(width: 34, height: 34)
                .contentShape(Rectangle())
        }
        .accessibilityLabel(title)
    }

    private func send(_ command: MediaControl) {
        Task { await hub.media.perform(command, on: player, dispatch: hub.external.send) }
    }
}
