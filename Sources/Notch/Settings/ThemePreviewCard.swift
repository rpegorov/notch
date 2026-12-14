import SwiftUI

struct ThemePreviewCard: View {
    let skin: Skin
    let selected: Bool
    var compact: Bool = false
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 7) {
                previewCanvas
                HStack(spacing: 6) {
                    Circle()
                        .fill(skin.fill)
                        .overlay(Circle().stroke(skin.accent, lineWidth: 1.5))
                        .frame(width: 11, height: 11)
                    Text(skin.title)
                        .font(.system(size: compact ? 11.5 : 12.5, weight: selected ? .semibold : .medium))
                        .foregroundStyle(.primary)
                        .lineLimit(1)
                    Spacer(minLength: 0)
                    if selected {
                        Image(systemName: "checkmark.circle.fill")
                            .font(.system(size: 13))
                            .foregroundStyle(skin.accent)
                    }
                }
            }
            .padding(compact ? 8 : 10)
            .background(
                selected ? skin.accent.opacity(0.11) : Color.primary.opacity(0.04),
                in: RoundedRectangle(cornerRadius: 12, style: .continuous)
            )
            .overlay {
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .strokeBorder(selected ? skin.accent : Color.primary.opacity(0.09), lineWidth: selected ? 1.5 : 1)
                    .allowsHitTesting(false)
            }
            .contentShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        }
        .buttonStyle(.plain)
    }

    private var previewCanvas: some View {
        let h: CGFloat = compact ? 64 : 84
        return ZStack(alignment: .top) {
            LinearGradient(
                colors: [
                    Color(red: 0.08, green: 0.12, blue: 0.24),
                    Color(red: 0.16, green: 0.14, blue: 0.30)
                ],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )

            VStack(spacing: 4) {
                HStack(spacing: 3) {
                    Capsule().fill(skin.accent.opacity(0.45)).frame(width: 18, height: 5)
                    Capsule().fill(skin.subtleFill).frame(width: 12, height: 5)
                    Spacer(minLength: 0)
                    if skin.isLight {
                        RoundedRectangle(cornerRadius: 3).fill(Color.black).frame(width: 24, height: 7)
                    }
                    Spacer(minLength: 0)
                    Circle().fill(skin.subtleFill).frame(width: 5, height: 5)
                    Circle().fill(skin.subtleFill).frame(width: 5, height: 5)
                }
                .padding(.horizontal, 7)
                .padding(.top, 5)

                HStack(spacing: 4) {
                    ForEach(0..<4, id: \.self) { index in
                        RoundedRectangle(cornerRadius: min(5, skin.radius * 0.25), style: .continuous)
                            .fill(index == 1 ? skin.accent.opacity(0.24) : skin.cardFill)
                            .overlay {
                                RoundedRectangle(cornerRadius: min(5, skin.radius * 0.25), style: .continuous)
                                    .strokeBorder(skin.cardBorder, lineWidth: 0.6)
                            }
                            .overlay(alignment: .topLeading) {
                                VStack(alignment: .leading, spacing: 3) {
                                    RoundedRectangle(cornerRadius: 1.5)
                                        .fill(index == 1 ? skin.accent : skin.text.opacity(0.7))
                                        .frame(width: compact ? 10 : 14, height: 2.5)
                                    RoundedRectangle(cornerRadius: 1.5)
                                        .fill(skin.mutedText.opacity(0.55))
                                        .frame(width: compact ? 14 : 18, height: 2)
                                }
                                .padding(4)
                            }
                    }
                }
                .padding(.horizontal, 7)
                .padding(.bottom, 6)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background {
                ZStack {
                    if skin.isGlass || skin.isLightModern {
                        NotchShape(topCornerRadius: 5, bottomCornerRadius: min(10, skin.radius * 0.45))
                            .fill(.ultraThinMaterial)
                    }
                    NotchShape(topCornerRadius: 5, bottomCornerRadius: min(10, skin.radius * 0.45))
                        .fill(skin.fill)
                }
            }
            .overlay {
                NotchShape(topCornerRadius: 5, bottomCornerRadius: min(10, skin.radius * 0.45))
                    .stroke(skin.cardBorder, lineWidth: 0.8)
            }
            .padding(.horizontal, compact ? 10 : 14)
            .padding(.bottom, 6)
        }
        .frame(height: h)
        .clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
    }
}

struct MusicIndicatorPreviewCard: View {
    let indicator: MusicIndicator
    let skin: Skin
    let selected: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            VStack(spacing: 6) {
                ZStack(alignment: .top) {
                    LinearGradient(
                        colors: [Color(red: 0.08, green: 0.13, blue: 0.26), Color(red: 0.17, green: 0.13, blue: 0.28)],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )

                    let resolved = indicator.resolved(for: skin)
                    if resolved == .hidden {
                        NotchShape(topCornerRadius: 5, bottomCornerRadius: 6)
                            .fill(Color.black)
                            .frame(width: 58, height: 18)
                    } else {
                        HStack(spacing: 0) {
                            ZStack {
                                RoundedRectangle(cornerRadius: resolved == .ring ? 6 : 3)
                                    .fill(skin.accent.opacity(0.85))
                                    .frame(width: 10, height: 10)
                                if resolved == .ring {
                                    Circle()
                                        .trim(from: 0, to: 0.65)
                                        .stroke(skin.accent, lineWidth: 1.5)
                                        .rotationEffect(.degrees(-90))
                                        .frame(width: 13, height: 13)
                                }
                            }
                            .frame(width: 20)

                            Color.black.frame(width: 44)
                                .overlay(alignment: .bottom) {
                                    if resolved == .bar {
                                        Capsule().fill(skin.accent).frame(width: 24, height: 1.5).padding(.bottom, 2)
                                    }
                                }

                            HStack(spacing: 1.5) {
                                Capsule().fill(skin.accent).frame(width: 1.5, height: 5)
                                Capsule().fill(skin.accent).frame(width: 1.5, height: 9)
                                Capsule().fill(skin.accent).frame(width: 1.5, height: 6)
                                Capsule().fill(skin.accent).frame(width: 1.5, height: 8)
                            }
                            .frame(width: 20)
                        }
                        .frame(height: 20)
                        .padding(.horizontal, 5)
                        .background(
                            resolved == .islands ? AnyShapeStyle(Color.clear) : AnyShapeStyle(Color.black),
                            in: NotchShape(topCornerRadius: 5, bottomCornerRadius: 7)
                        )
                    }
                }
                .frame(height: 36)
                .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))

                HStack(spacing: 4) {
                    Text(indicator.title)
                        .font(.system(size: 11, weight: selected ? .semibold : .medium))
                        .foregroundStyle(.primary)
                        .lineLimit(1)
                    if selected {
                        Image(systemName: "checkmark.circle.fill")
                            .font(.system(size: 11))
                            .foregroundStyle(skin.accent)
                    }
                }
            }
            .padding(7)
            .background(
                selected ? skin.accent.opacity(0.11) : Color.primary.opacity(0.04),
                in: RoundedRectangle(cornerRadius: 10, style: .continuous)
            )
            .overlay {
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .strokeBorder(selected ? skin.accent : Color.primary.opacity(0.08), lineWidth: selected ? 1.5 : 1)
                    .allowsHitTesting(false)
            }
            .contentShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        }
        .buttonStyle(.plain)
    }
}
