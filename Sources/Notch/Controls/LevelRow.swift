import SwiftUI

enum HUDPosition: String, CaseIterable {
    case notch, floating, bottom

    var label: String {
        switch self {
        case .notch: "Вырез"
        case .floating: "Под вырезом"
        case .bottom: "Внизу"
        }
    }

    static var current: Self {
        Self(rawValue: UserDefaults.standard.string(forKey: "hud.position") ?? "") ?? .notch
    }

    func rect(size: CGSize, visible: CGRect) -> CGRect {
        let width = min(visible.width, size.width)
        let height = min(visible.height, size.height)
        let gap = min(self == .bottom ? 48.0 : 12.0, visible.height - height)
        let y = self == .bottom ? visible.minY + gap : visible.maxY - gap - height
        return CGRect(x: (visible.midX - width / 2).rounded(), y: y, width: width, height: height)
    }
}

enum HUDStyle: String, CaseIterable {
    case contour, line, segments, dial
    var label: String {
        switch self {
        case .contour: "Контур"
        case .line: "Линия"
        case .segments: "Сегменты"
        case .dial: "Кольцо"
        }
    }
    var size: CGSize {
        switch self {
        case .contour: CGSize(width: 348, height: 64)
        case .line: CGSize(width: 298, height: 42)
        case .segments: CGSize(width: 326, height: 54)
        case .dial: CGSize(width: 272, height: 68)
        }
    }
    static var current: Self {
        Self(rawValue: UserDefaults.standard.string(forKey: "hud.style") ?? "") ?? .contour
    }
}

enum HUDMotion: String, CaseIterable {
    case smooth, spring, slide, off
    var label: String {
        switch self {
        case .smooth: "Плавно"
        case .spring: "Пружина"
        case .slide: "Сверху"
        case .off: "Нет"
        }
    }
    var animation: Animation? {
        switch self {
        case .smooth: .easeInOut(duration: 0.22)
        case .spring: .spring(duration: 0.38, bounce: 0.32)
        case .slide: .easeOut(duration: 0.26)
        case .off: nil
        }
    }
    var transition: AnyTransition {
        switch self {
        case .smooth: .opacity
        case .spring: .scale(scale: 0.74, anchor: .top).combined(with: .opacity)
        case .slide: .move(edge: .top).combined(with: .opacity)
        case .off: .identity
        }
    }
}

enum HUDTint: String, CaseIterable {
    case mint, white, auto
    var label: String {
        switch self {
        case .mint: "Мята"
        case .white: "Белый"
        case .auto: "По событию"
        }
    }
    func color(_ kind: LevelHUD.Kind) -> Color {
        switch self {
        case .mint: .mint
        case .white: .white
        case .auto:
            switch kind {
            case .volume: .cyan
            case .mute: .orange
            case .brightness: .yellow
            case .contrast, .keyboard: .purple
            }
        }
    }
}

struct LevelRow: View {
    @Environment(\.accessibilityReduceMotion) private var reduce
    @AppStorage("hud.style") private var style = HUDStyle.contour
    @AppStorage("hud.motion") private var motion = HUDMotion.smooth
    @AppStorage("hud.tint") private var tint = HUDTint.mint
    @AppStorage("hud.percent") private var percent = true
    @State private var visible = false
    let hud: LevelHUD
    var example: HUDStyle? = nil

    private var design: HUDStyle { example ?? style }
    private var color: Color { hud.locked ? .gray : tint.color(hud.kind) }
    private var animation: Animation? { reduce ? nil : motion.animation }
    private var level: Double { visible || animation == nil ? hud.level ?? 0 : 0 }

    var body: some View {
        HStack(spacing: 12) {
            ZStack {
                if design == .dial {
                    Circle().stroke(.white.opacity(0.16), lineWidth: 4)
                    Circle().trim(from: 0, to: level)
                        .stroke(color, style: StrokeStyle(lineWidth: 4, lineCap: .round))
                        .rotationEffect(.degrees(-90))
                }
                Image(systemName: hud.locked ? "lock.fill" : hud.symbol)
                    .font(.system(size: design == .dial ? 16 : 18, weight: .medium))
                    .foregroundStyle(color)
                    .contentTransition(.opacity)
            }.frame(width: design == .dial ? 46 : 26, height: design == .dial ? 46 : 26)
            switch design {
            case .dial:
                VStack(alignment: .leading, spacing: 1) {
                    Text(hud.kind.title).font(.callout.weight(.medium))
                    reading.font(.title3.bold())
                }.frame(maxWidth: .infinity, alignment: .leading)
            case .contour:
                VStack(spacing: 6) {
                    HStack {
                        Text(hud.kind.title).fontWeight(.medium)
                        Spacer()
                        reading
                    }
                    if hud.level != nil { meter.frame(height: 6) }
                }
            case .line, .segments:
                if hud.locked || hud.kind == .mute || hud.level == nil {
                    Text(hud.kind.title).frame(maxWidth: .infinity, alignment: .leading)
                } else {
                    meter.frame(height: design == .line ? 4 : 16)
                }
                reading
            }
        }
        .font(.callout)
        .lineLimit(1)
        .minimumScaleFactor(0.75)
        .offset(y: !visible && !reduce && motion == .slide ? -22 : 0)
        .scaleEffect(!visible && !reduce && motion == .spring ? 0.8 : 1)
        .onAppear { withAnimation(animation) { visible = true } }
        .animation(animation, value: hud)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(hud.kind.title)
        .accessibilityValue(hud.detail)
    }

    @ViewBuilder private var reading: some View {
        if hud.locked || (percent && hud.kind != .mute && hud.level != nil) {
            Text(hud.detail).monospacedDigit().contentTransition(.numericText(value: hud.level ?? 0))
        }
    }

    private var meter: some View {
        GeometryReader { bounds in
            ZStack(alignment: .leading) {
                Color.white.opacity(0.17)
                LinearGradient(colors: [color, design == .contour ? .white : color],
                               startPoint: .leading, endPoint: .trailing)
                    .frame(width: bounds.size.width * level)
            }.mask {
                if design == .segments {
                    HStack(spacing: 3) {
                        ForEach(0..<16, id: \.self) { _ in RoundedRectangle(cornerRadius: 2) }
                    }
                } else { Capsule() }
            }
        }
    }
}
