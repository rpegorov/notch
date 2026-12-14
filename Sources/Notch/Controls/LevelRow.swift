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
    case inline, pill, bottomBar

    init?(rawValue: String) {
        switch rawValue {
        case "inline", "contour", "line": self = .inline
        case "pill", "dial": self = .pill
        case "bottomBar", "segments": self = .bottomBar
        default: return nil
        }
    }

    var label: String {
        switch self {
        case .inline: "Справа и слева"
        case .pill: "Плавающая капсула"
        case .bottomBar: "Полоска снизу"
        }
    }

    static func resolve(rawValue: String?) -> Self {
        rawValue.flatMap(Self.init(rawValue:)) ?? .inline
    }

    static var current: Self {
        resolve(rawValue: UserDefaults.standard.string(forKey: "hud.style"))
    }

    // Compatibility aliases so untouched Wave 2 callers continue compiling during Wave 1.
    static var contour: Self { .inline }
    static var line: Self { .pill }

    var earWidth: CGFloat { 84 }

    func contentSize(cameraWidth: CGFloat = 188, inset: CGFloat = 32) -> CGSize {
        switch self {
        case .inline:
            CGSize(width: cameraWidth + 2 * earWidth, height: max(inset, 32))
        case .pill:
            CGSize(width: 216, height: 34)
        case .bottomBar:
            CGSize(width: max(cameraWidth + 24, 224), height: max(inset, 28) + 20)
        }
    }

    var size: CGSize {
        switch self {
        case .pill:
            contentSize(cameraWidth: 188, inset: 0)
        case .bottomBar:
            CGSize(width: 224, height: 20)
        case .inline:
            CGSize(width: 356, height: 32)
        }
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
    @AppStorage("hud.style") private var style = HUDStyle.inline
    @AppStorage("hud.motion") private var motion = HUDMotion.smooth
    @AppStorage("hud.tint") private var tint = HUDTint.auto
    @AppStorage("hud.percent") private var percent = true
    @State private var visible = false

    let hud: LevelHUD
    var example: HUDStyle? = nil
    var cameraWidth: CGFloat = 188
    var inset: CGFloat = 32

    init(
        hud: LevelHUD,
        example: HUDStyle? = nil,
        cameraWidth: CGFloat = 188,
        inset: CGFloat = 32
    ) {
        self.hud = hud
        self.example = example
        self.cameraWidth = cameraWidth
        self.inset = inset
    }

    private var design: HUDStyle { example ?? style }
    private var color: Color { hud.locked ? .gray : tint.color(hud.kind) }
    private var animation: Animation? { reduce ? nil : motion.animation }
    private var level: Double { visible || animation == nil ? hud.level ?? 0 : 0 }

    var body: some View {
        Group {
            switch design {
            case .inline:
                inlineLayout
            case .pill:
                compactBarLayout(
                    spacing: 8,
                    iconSize: 14,
                    iconWidth: 18,
                    titleSize: 12,
                    barHeight: 4.5,
                    readingSize: 11.5,
                    rowHeight: 34
                )
            case .bottomBar:
                compactBarLayout(
                    spacing: 7,
                    iconSize: 11,
                    iconWidth: 14,
                    titleSize: 10.5,
                    barHeight: 4.5,
                    readingSize: 10.5,
                    rowHeight: 20
                )
            }
        }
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

    private var inlineLayout: some View {
        let earHeight = max(inset, 32)
        return HStack(spacing: 0) {
            HStack(spacing: 5) {
                Image(systemName: hud.locked ? "lock.fill" : hud.symbol)
                    .font(.system(size: 13.5, weight: .semibold))
                    .foregroundStyle(color)
                    .frame(width: 16)
                    .contentTransition(.opacity)
                Text(shortTitle)
                    .font(.system(size: 11.5, weight: .medium))
            }
            .padding(.leading, 8)
            .padding(.trailing, 4)
            .frame(width: design.earWidth, height: earHeight, alignment: .leading)

            Color.clear.frame(width: cameraWidth, height: earHeight)

            HStack(spacing: 5) {
                if hud.locked || hud.level == nil {
                    reading
                        .font(.system(size: 10.5, weight: .medium))
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, alignment: .trailing)
                } else {
                    meter.frame(height: 4)
                    reading
                        .font(.system(size: 11, weight: .medium).monospacedDigit())
                        .fixedSize(horizontal: true, vertical: false)
                }
            }
            .padding(.leading, 4)
            .padding(.trailing, 8)
            .frame(width: design.earWidth, height: earHeight, alignment: .trailing)
        }
    }

    private func compactBarLayout(
        spacing: CGFloat,
        iconSize: CGFloat,
        iconWidth: CGFloat,
        titleSize: CGFloat,
        barHeight: CGFloat,
        readingSize: CGFloat,
        rowHeight: CGFloat
    ) -> some View {
        HStack(spacing: spacing) {
            Image(systemName: hud.locked ? "lock.fill" : hud.symbol)
                .font(.system(size: iconSize, weight: .semibold))
                .foregroundStyle(color)
                .frame(width: iconWidth)
                .contentTransition(.opacity)
            if hud.locked || hud.level == nil {
                Text(hud.kind.title)
                    .font(.system(size: titleSize, weight: .medium))
                    .frame(maxWidth: .infinity, alignment: .leading)
            } else {
                meter.frame(height: barHeight)
            }
            reading
                .font(.system(size: readingSize, weight: .medium).monospacedDigit())
                .fixedSize(horizontal: true, vertical: false)
        }
        .padding(.horizontal, 10)
        .frame(height: rowHeight)
    }

    private var shortTitle: String {
        switch hud.kind {
        case .volume: "Звук"
        case .mute: "Выкл."
        case .brightness: "Яркость"
        case .keyboard: "Клавиши"
        case .contrast: "Контраст"
        }
    }

    @ViewBuilder private var reading: some View {
        if hud.locked || (percent && hud.kind != .mute && hud.level != nil) {
            Text(hud.detail)
                .monospacedDigit()
                .contentTransition(.numericText(value: hud.level ?? 0))
        }
    }

    private var meter: some View {
        GeometryReader { bounds in
            ZStack(alignment: .leading) {
                Capsule().fill(.primary.opacity(0.17))
                Capsule()
                    .fill(
                        LinearGradient(
                            colors: [color, color.opacity(0.85)],
                            startPoint: .leading,
                            endPoint: .trailing
                        )
                    )
                    .frame(width: max(0, bounds.size.width * level))
            }
            .frame(height: bounds.size.height)
        }
    }
}
