import SwiftUI

/// Decorative waveform. Only the elapsed fraction comes from the player.
struct WaveSeek: View {
    let player: UnifiedPlayer
    let skin: Skin
    @Binding var draft: Double?
    let commit: (Double) -> Void

    private var position: Double {
        MediaModel.clampSeek(draft ?? player.position, duration: player.duration)
    }

    var body: some View {
        GeometryReader { proxy in
            let width = max(1, proxy.size.width)
            HStack(spacing: 1) {
                ForEach(0..<56, id: \.self) { index in
                    let x = Double(index)
                    Capsule()
                        .fill(x / 56 < position / player.duration ? skin.accent : skin.text.opacity(0.24))
                        .frame(height: 4 + abs(sin(x * 1.28) * cos(x * 0.21)) * 20)
                }
            }
            .frame(width: width, height: 28)
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 0)
                .onChanged { draft = target($0.location.x, width) }
                .onEnded {
                    draft = nil
                    commit(target($0.location.x, width))
                })
        }
        .frame(height: 28)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Позиция трека")
        .accessibilityValue(MediaModel.timeText(position))
        .accessibilityAdjustableAction { direction in
            commit(MediaModel.clampSeek(position + (direction == .increment ? 5 : -5), duration: player.duration))
        }
    }

    private func target(_ x: CGFloat, _ width: CGFloat) -> Double {
        MediaModel.clampSeek(x / width * player.duration, duration: player.duration)
    }
}
