import SwiftUI
import AppKit

public struct AboutView: View {
    @Environment(\.colorScheme) private var colorScheme
    @Bindable var engine = PowerSourceEngine.shared
    public var onDone: () -> Void

    private let githubURL = URL(string: "https://github.com/Rabbit-Spec/macOS-SysPulse")!

    public init(onDone: @escaping () -> Void) {
        self.onDone = onDone
    }

    private var isDark: Bool {
        colorScheme == .dark
    }

    private var rowDivider: some View {
        Divider()
            .overlay(isDark ? Color.white.opacity(0.08) : Color.black.opacity(0.07))
    }

    public var body: some View {
        VStack(spacing: 0) {
            VStack(spacing: 6) {
                PowerGlassAppIconView(size: 64)
                    .padding(.bottom, 4)

                Text("SysPulse")
                    .font(.system(size: 18, weight: .bold, design: .rounded))
                    .foregroundStyle(.primary)

                Text("专为 macOS 打造的智能系统管家")
                    .font(.system(size: 12, weight: .regular))
                    .foregroundStyle(.secondary)

                Text(AppMetadata.fullVersionDisplay)
                    .font(.system(size: 11, weight: .medium, design: .monospaced))
                    .foregroundStyle(.secondary.opacity(0.85))
            }
            .frame(maxWidth: .infinity)
            .padding(.top, 8)
            .padding(.bottom, 16)

            rowDivider

            HStack(alignment: .center, spacing: 12) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("作者")
                        .font(.system(size: 13, weight: .semibold, design: .rounded))
                        .foregroundStyle(.primary)
                    Text("Rabbit-Spec")
                        .font(.system(size: 11.5))
                        .foregroundStyle(.secondary)
                }

                Spacer()

                Button {
                    NSWorkspace.shared.open(githubURL)
                } label: {
                    Text("打开 GitHub")
                        .font(.system(size: 11.5, weight: .semibold, design: .rounded))
                        .foregroundStyle(.primary)
                        .padding(.horizontal, 12)
                        .frame(height: 26)
                        .background(Capsule(style: .continuous).fill(isDark ? Color.white.opacity(0.09) : Color.black.opacity(0.06)))
                }
                .buttonStyle(.plain)
                .pointingHandOnHover()
                .accessibilityLabel("在浏览器中打开作者 GitHub 主页")
                .help("在浏览器中打开 GitHub 主页")
            }
            .padding(.vertical, 11)

            rowDivider

            HStack {
                Text("硬件平台")
                    .font(.system(size: 13, weight: .semibold, design: .rounded))
                    .foregroundStyle(.primary)
                Spacer()
                Text(MacHardwareInfo.shared.platformName)
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
            }
            .padding(.vertical, 11)

            rowDivider

            HStack {
                Text("连接 UPS")
                    .font(.system(size: 13, weight: .semibold, design: .rounded))
                    .foregroundStyle(.primary)
                Spacer()
                Text(FeatureToggleManager.shared.enablePluginUPSManager ? engine.telemetry.pairedUPSDescription : "UPS 插件未启用")
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
            }
            .padding(.vertical, 11)

            rowDivider
                .padding(.bottom, 14)

            HStack {
                Text("© 2026 Rabbit-Spec. All rights reserved.")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)

                Spacer()

                Button(action: onDone) {
                    Text("完成")
                        .font(.system(size: 12.5, weight: .semibold, design: .rounded))
                        .foregroundStyle(isDark ? Color.black : Color.white)
                        .padding(.horizontal, 18)
                        .frame(height: 28)
                        .background(Capsule(style: .continuous).fill(isDark ? Color.white : Color(white: 0.15)))
                }
                .buttonStyle(.plain)
                .pointingHandOnHover()
                .keyboardShortcut(.defaultAction)
            }
        }
        .padding(20)
        .frame(width: 408)
        .activeLiquidPanelSubstrate()
    }
}
