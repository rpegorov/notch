import SwiftUI

/// Compact circular countdown badge used inside the closed notch and Settings preview.
struct CountdownRingBadge: View {
    let progress: Double
    let color: Color
    var symbol: String = "video.fill"
    var size: CGFloat = 22

    var body: some View {
        ZStack {
            Circle()
                .stroke(Color.white.opacity(0.18), lineWidth: 2.2)
            Circle()
                .trim(from: 0, to: min(1, max(0, progress)))
                .stroke(color, style: StrokeStyle(lineWidth: 2.2, lineCap: .round))
                .rotationEffect(.degrees(-90))
            Image(systemName: symbol)
                .font(.system(size: size * 0.42, weight: .semibold))
                .foregroundStyle(color)
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }
}

/// Flush notch countdown view displayed around the camera when a meeting approaches.
struct MeetingCountdownNotch: View {
    @Environment(Hub.self) private var hub

    static let shoulder: CGFloat = 46

    let countdown: ActiveMeetingCountdown
    let skin: Skin
    let gap: CGFloat

    private var ringColor: Color {
        if countdown.isUrgent { return .orange }
        if let color = countdown.event.color {
            return Color(red: color.red, green: color.green, blue: color.blue)
        }
        return skin.accent
    }

    private var iconSymbol: String {
        countdown.event.meetingURL != nil ? "video.fill" : "calendar"
    }

    var body: some View {
        HStack(spacing: 0) {
            Button {
                hub.surface.open(.now)
            } label: {
                CountdownRingBadge(
                    progress: countdown.progress,
                    color: ringColor,
                    symbol: iconSymbol
                )
                .frame(width: Self.shoulder)
                .frame(maxHeight: .infinity)
                .contentShape(Rectangle())
            }
            .help("\(countdown.event.title) · \(AgendaFormat.timeRange(countdown.event))")
            .accessibilityLabel("Скоро встреча: \(countdown.event.title)")

            Color.black
                .frame(width: gap)
                .contentShape(Rectangle())
                .onTapGesture { hub.surface.open(.now) }
                .accessibilityLabel("Открыть Notch")

            Button {
                if countdown.event.meetingURL != nil {
                    hub.agenda.join(countdown.event)
                } else {
                    hub.surface.open(.now)
                }
            } label: {
                Text(countdown.countdownText)
                    .font(.system(size: 11, weight: .semibold).monospacedDigit())
                    .lineLimit(1)
                    .minimumScaleFactor(0.75)
                    .foregroundStyle(countdown.isUrgent ? Color.orange : skin.text)
                    .frame(width: Self.shoulder)
                    .frame(maxHeight: .infinity)
                    .contentShape(Rectangle())
            }
            .help(countdown.event.meetingURL != nil ? "Войти во встречу" : countdown.event.title)
            .accessibilityLabel("До начала \(countdown.countdownText)")
        }
        .buttonStyle(.plain)
        .styled(skin)
        .contextMenu {
            if countdown.event.meetingURL != nil {
                Button("Войти во встречу") {
                    hub.agenda.join(countdown.event)
                }
            }
            Button("Открыть главный экран") {
                hub.surface.open(.now)
            }
            Button("Скрыть таймер") {
                hub.agenda.dismissCountdown(for: countdown.event)
            }
        }
    }
}
