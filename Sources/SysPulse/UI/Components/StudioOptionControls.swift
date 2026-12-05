import SwiftUI

public enum StudioSegmentSize {
    case large
    case regular
    case compact

    var height: CGFloat {
        switch self {
        case .large: return 30
        case .regular: return 26
        case .compact: return 22
        }
    }

    var fontSize: CGFloat {
        switch self {
        case .large: return 13
        case .regular: return 12
        case .compact: return 11
        }
    }

    var iconSize: CGFloat {
        switch self {
        case .large: return 12
        case .regular: return 11
        case .compact: return 10
        }
    }

    var horizontalPadding: CGFloat {
        switch self {
        case .large: return 16
        case .regular: return 10
        case .compact: return 8
        }
    }
}

/// 全应用统一的单选分段轨道容器（共享半透明胶囊轨道 + 高对比反色选中态）
public struct StudioSegmentedTrack<Content: View>: View {
    @Environment(\.colorScheme) private var colorScheme
    private let spacing: CGFloat
    private let expand: Bool
    private let content: () -> Content

    public init(
        spacing: CGFloat = 2,
        expand: Bool = false,
        @ViewBuilder content: @escaping () -> Content
    ) {
        self.spacing = spacing
        self.expand = expand
        self.content = content
    }

    public var body: some View {
        HStack(spacing: spacing) {
            content()
        }
        .padding(3)
        .frame(maxWidth: expand ? .infinity : nil)
        .background(
            Capsule(style: .continuous)
                .fill(colorScheme == .dark ? Color.white.opacity(0.06) : Color.black.opacity(0.045))
                .overlay(
                    Capsule(style: .continuous)
                        .strokeBorder(
                            colorScheme == .dark ? Color.white.opacity(0.09) : Color.black.opacity(0.07),
                            lineWidth: 0.6
                        )
                )
        )
    }
}

/// 轨道内的标准单选项胶囊
public struct StudioSegmentPill: View {
    @Environment(\.colorScheme) private var colorScheme
    private let title: String
    private let icon: String?
    private let iconTint: Color?
    private let dotColor: Color?
    private let badge: String?
    private let badgeTint: Color?
    private let secondaryBadge: String?
    private let isSelected: Bool
    private let accentColor: Color?
    private let size: StudioSegmentSize
    private let expand: Bool
    private let isDisabled: Bool
    private let action: () -> Void

    public init(
        title: String,
        icon: String? = nil,
        iconTint: Color? = nil,
        dotColor: Color? = nil,
        badge: String? = nil,
        badgeTint: Color? = nil,
        secondaryBadge: String? = nil,
        isSelected: Bool,
        accentColor: Color? = nil,
        size: StudioSegmentSize = .regular,
        expand: Bool = false,
        isDisabled: Bool = false,
        action: @escaping () -> Void
    ) {
        self.title = title
        self.icon = icon
        self.iconTint = iconTint
        self.dotColor = dotColor
        self.badge = badge
        self.badgeTint = badgeTint
        self.secondaryBadge = secondaryBadge
        self.isSelected = isSelected
        self.accentColor = accentColor
        self.size = size
        self.expand = expand
        self.isDisabled = isDisabled
        self.action = action
    }

    private var selectedForeground: Color {
        if accentColor != nil {
            return .white
        }
        return colorScheme == .dark ? Color.black : Color.white
    }

    private var unselectedForeground: Color {
        colorScheme == .dark ? Color.white.opacity(0.72) : Color.black.opacity(0.62)
    }

    private var selectedFill: Color {
        if let accentColor {
            return accentColor.opacity(colorScheme == .dark ? 0.88 : 0.94)
        }
        return colorScheme == .dark ? Color.white : Color(white: 0.15)
    }

    public var body: some View {
        Button {
            withAnimation(.easeInOut(duration: 0.15)) {
                action()
            }
        } label: {
            HStack(spacing: 4.5) {
                if let dotColor {
                    Circle()
                        .fill(isSelected && accentColor != nil ? Color.white.opacity(0.92) : dotColor)
                        .frame(width: 6, height: 6)
                }

                if let icon {
                    Image(systemName: icon)
                        .font(.system(size: size.iconSize, weight: .semibold))
                        .foregroundStyle(isSelected ? selectedForeground : (iconTint ?? unselectedForeground))
                }

                Text(title)
                    .font(.system(size: size.fontSize, weight: isSelected ? .bold : .medium, design: .rounded))
                    .foregroundStyle(isSelected ? selectedForeground : unselectedForeground)
                    .lineLimit(1)

                if let badge, !badge.isEmpty {
                    let bFg: Color = {
                        if isSelected && accentColor != nil {
                            return .white
                        }
                        if let badgeTint {
                            return badgeTint
                        }
                        return isSelected ? selectedForeground.opacity(0.82) : unselectedForeground
                    }()
                    let bBg: Color = {
                        if isSelected && accentColor != nil {
                            return Color.white.opacity(0.22)
                        }
                        if let badgeTint {
                            return badgeTint.opacity(isSelected ? 0.22 : 0.15)
                        }
                        return isSelected
                            ? (colorScheme == .dark ? Color.black.opacity(0.12) : Color.white.opacity(0.18))
                            : (colorScheme == .dark ? Color.white.opacity(0.09) : Color.black.opacity(0.06))
                    }()
                    Text(badge)
                        .font(.system(size: 10, weight: .bold, design: .monospaced))
                        .foregroundStyle(bFg)
                        .padding(.horizontal, 5)
                        .padding(.vertical, 1)
                        .background(Capsule(style: .continuous).fill(bBg))
                        .lineLimit(1)
                }

                if let secondaryBadge, !secondaryBadge.isEmpty {
                    Text(secondaryBadge)
                        .font(.system(size: 10, weight: .semibold, design: .monospaced))
                        .foregroundStyle(isSelected ? selectedForeground.opacity(0.72) : unselectedForeground.opacity(0.85))
                        .lineLimit(1)
                }
            }
            .padding(.horizontal, size.horizontalPadding)
            .frame(maxWidth: expand ? .infinity : nil)
            .frame(height: size.height)
            .background(
                Capsule(style: .continuous)
                    .fill(isSelected ? selectedFill : Color.clear)
            )
            .contentShape(Capsule(style: .continuous))
        }
        .buttonStyle(.plain)
        .pointingHandOnHover()
        .disabled(isDisabled)
        .opacity(isDisabled ? 0.55 : 1.0)
    }
}

/// 统一的辅助动作 / 状态开关胶囊（如推荐/全选/清空、排序、多选、隐藏文件夹等）
public struct StudioActionPill: View {
    @Environment(\.colorScheme) private var colorScheme
    private let title: String
    private let icon: String?
    private let trailingIcon: String?
    private let isActive: Bool
    private let activeTint: Color
    private let isDisabled: Bool
    private let action: () -> Void

    public init(
        title: String,
        icon: String? = nil,
        trailingIcon: String? = nil,
        isActive: Bool = false,
        activeTint: Color = .cyan,
        isDisabled: Bool = false,
        action: @escaping () -> Void
    ) {
        self.title = title
        self.icon = icon
        self.trailingIcon = trailingIcon
        self.isActive = isActive
        self.activeTint = activeTint
        self.isDisabled = isDisabled
        self.action = action
    }

    private var idleForeground: Color {
        colorScheme == .dark ? Color.white.opacity(0.74) : Color.black.opacity(0.65)
    }

    private var idleFill: Color {
        colorScheme == .dark ? Color.white.opacity(0.065) : Color.black.opacity(0.045)
    }

    private var idleBorder: Color {
        colorScheme == .dark ? Color.white.opacity(0.10) : Color.black.opacity(0.08)
    }

    public var body: some View {
        Button(action: action) {
            HStack(spacing: 4.5) {
                if let icon {
                    Image(systemName: icon)
                        .font(.system(size: 10.5, weight: .semibold))
                }

                Text(title)
                    .font(.system(size: 11.5, weight: isActive ? .semibold : .medium, design: .rounded))
                    .lineLimit(1)

                if let trailingIcon {
                    Image(systemName: trailingIcon)
                        .font(.system(size: 9.5, weight: .bold))
                }
            }
            .foregroundStyle(isActive ? activeTint : idleForeground)
            .padding(.horizontal, 10)
            .frame(height: 26)
            .background(
                Capsule(style: .continuous)
                    .fill(isActive ? activeTint.opacity(0.14) : idleFill)
                    .overlay(
                        Capsule(style: .continuous)
                            .strokeBorder(isActive ? activeTint.opacity(0.35) : idleBorder, lineWidth: 0.7)
                    )
            )
            .contentShape(Capsule(style: .continuous))
        }
        .buttonStyle(.plain)
        .pointingHandOnHover()
        .disabled(isDisabled)
        .opacity(isDisabled ? 0.5 : 1.0)
    }
}
