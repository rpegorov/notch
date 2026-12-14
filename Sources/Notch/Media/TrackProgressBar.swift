import SwiftUI

struct TrackProgressBar: View {
    @Environment(\.accessibilityReduceMotion) private var reduce
    @State private var isHovering = false
    @State private var isDragging = false

    let player: UnifiedPlayer
    let skin: Skin
    @Binding var draft: Double?
    var showTimestamps: Bool = true
    var compact: Bool = false
    let commit: (Double) -> Void

    init(
        player: UnifiedPlayer,
        skin: Skin,
        draft: Binding<Double?>,
        showTimestamps: Bool = true,
        compact: Bool = false,
        commit: @escaping (Double) -> Void
    ) {
        self.player = player
        self.skin = skin
        self._draft = draft
        self.showTimestamps = showTimestamps
        self.compact = compact
        self.commit = commit
    }

    private var displayedPosition: Double {
        MediaModel.clampSeek(draft ?? player.position, duration: player.duration)
    }

    private var progress: Double {
        guard player.duration > 0 else { return 0 }
        return min(1, max(0, displayedPosition / player.duration))
    }

    private var isInteractive: Bool { isHovering || isDragging }

    private var railHeight: CGFloat {
        if compact {
            return isInteractive ? 6 : 4
        }
        return isInteractive ? 7 : 5
    }

    var body: some View {
        VStack(spacing: showTimestamps ? 4 : 0) {
            GeometryReader { proxy in
                let width = max(1, proxy.size.width)
                let filledWidth = max(0, width * progress)
                let thumbSize: CGFloat = 10
                let thumbOffset = min(max(0, filledWidth - thumbSize / 2), max(0, width - thumbSize))

                ZStack(alignment: .leading) {
                    Capsule()
                        .fill(skin.text.opacity(skin.isLight ? 0.12 : 0.16))
                        .frame(height: railHeight)

                    Capsule()
                        .fill(
                            LinearGradient(
                                colors: [skin.accent, skin.highlight],
                                startPoint: .leading,
                                endPoint: .trailing
                            )
                        )
                        .frame(width: filledWidth, height: railHeight)
                        .shadow(
                            color: skin.accent.opacity(isInteractive ? 0.45 : 0.25),
                            radius: isInteractive ? 5 : 3
                        )

                    if isInteractive && player.duration > 0 {
                        Circle()
                            .fill(skin.isLightModern ? skin.accent : .white)
                            .overlay(Circle().stroke(skin.accent.opacity(0.45), lineWidth: 1))
                            .frame(width: thumbSize, height: thumbSize)
                            .shadow(color: .black.opacity(0.28), radius: 2, y: 1)
                            .offset(x: thumbOffset)
                            .transition(.scale.combined(with: .opacity))
                    }
                }
                .frame(width: width, height: compact ? 12 : 16, alignment: .center)
                .contentShape(Rectangle())
                .gesture(
                    DragGesture(minimumDistance: 0)
                        .onChanged { value in
                            guard player.duration > 0 else { return }
                            isDragging = true
                            draft = target(value.location.x, width)
                        }
                        .onEnded { value in
                            isDragging = false
                            guard player.duration > 0 else {
                                draft = nil
                                return
                            }
                            let seekTarget = target(value.location.x, width)
                            draft = nil
                            commit(seekTarget)
                        }
                )
            }
            .frame(height: compact ? 12 : 16)
            .onHover { isHovering = $0 }
            .onDisappear {
                isHovering = false
                isDragging = false
            }
            .animation(reduce ? nil : .snappy(duration: 0.16), value: isInteractive)

            if showTimestamps {
                HStack {
                    Text(MediaModel.timeText(displayedPosition))
                    Spacer()
                    Text("-" + MediaModel.timeText(max(0, player.duration - displayedPosition)))
                }
                .font(.caption2.monospacedDigit())
                .foregroundStyle(skin.mutedText)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Позиция трека")
        .accessibilityValue("\(MediaModel.timeText(displayedPosition)) из \(MediaModel.timeText(player.duration))")
        .accessibilityAdjustableAction { direction in
            guard player.duration > 0 else { return }
            let delta: Double = direction == .increment ? 5 : -5
            commit(MediaModel.clampSeek(displayedPosition + delta, duration: player.duration))
        }
    }

    private func target(_ x: CGFloat, _ width: CGFloat) -> Double {
        let fraction = width > 0 ? min(1, max(0, Double(x / width))) : 0
        return MediaModel.clampSeek(fraction * player.duration, duration: player.duration)
    }
}
