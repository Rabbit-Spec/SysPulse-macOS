import SwiftUI
import AppKit

struct PortalDiagnosticsSheetView: View {
    @Bindable var pluginManager: PSPortalPluginManager
    @Bindable var diagManager = PortalDiagnosticsManager.shared
    let theme: LiquidGlassTheme
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.dismiss) private var dismiss
    @State private var copiedNotice = false

    private let envColumns = [
        GridItem(.flexible(), spacing: 10),
        GridItem(.flexible(), spacing: 10)
    ]

    var body: some View {
        VStack(spacing: 14) {
            sheetHeader
            environmentSection
            traceSection
            footerBar
        }
        .padding(18)
        .frame(width: 720)
        .background(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .fill(colorScheme == .dark ? Color(red: 0.11, green: 0.12, blue: 0.15) : Color(red: 0.96, green: 0.97, blue: 0.99))
        )
        .foregroundStyle(theme.primaryText)
        .onAppear {
            diagManager.runEnvironmentCheck(manager: pluginManager)
        }
        .onDisappear {
            if diagManager.isTracing {
                diagManager.stopTrace(manager: pluginManager, userInitiated: true)
            }
        }
    }

    // MARK: - 顶栏

    private var sheetHeader: some View {
        HStack(spacing: 10) {
            Image(systemName: "stethoscope")
                .font(.system(size: 16, weight: .bold))
                .foregroundStyle(Color.blue)
                .frame(width: 30, height: 30)
                .background(Circle().fill(Color.blue.opacity(0.14)))

            VStack(alignment: .leading, spacing: 2) {
                Text("连接诊断")
                    .font(.system(size: 16, weight: .bold, design: .rounded))
                Text("仅对已填的 PS5 与 PS Portal IP 做定点只读检查与握手追踪")
                    .font(.system(size: 11))
                    .foregroundStyle(theme.secondaryText)
            }

            Spacer()

            Button {
                dismiss()
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 11, weight: .bold))
                    .foregroundStyle(theme.secondaryText)
                    .frame(width: 26, height: 26)
                    .background(Circle().fill(theme.pillFill))
            }
            .buttonStyle(.plain)
            .pointingHandOnHover()
            .keyboardShortcut(.cancelAction)
        }
    }

    // MARK: - 区块 1：基础环境检查（2×3 网格）

    private var environmentSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("基础环境检查")
                    .font(.system(size: 13.5, weight: .bold, design: .rounded))

                Spacer()

                Button {
                    diagManager.runEnvironmentCheck(manager: pluginManager)
                } label: {
                    HStack(spacing: 5) {
                        if diagManager.isCheckingEnv {
                            ProgressView().controlSize(.mini)
                        } else {
                            Image(systemName: "arrow.clockwise")
                                .font(.system(size: 11, weight: .semibold))
                        }
                        Text(diagManager.isCheckingEnv ? "检查中…" : "重新检查")
                            .font(.system(size: 11.5, weight: .semibold))
                    }
                    .foregroundStyle(theme.primaryText)
                    .padding(.horizontal, 11)
                    .padding(.vertical, 5)
                    .background(
                        Capsule()
                            .fill(theme.pillFill)
                            .overlay(Capsule().strokeBorder(theme.studioCardBorder, lineWidth: 0.7))
                    )
                }
                .buttonStyle(.plain)
                .pointingHandOnHover()
                .disabled(diagManager.isCheckingEnv)
            }

            LazyVGrid(columns: envColumns, spacing: 8) {
                ForEach(diagManager.envItems) { item in
                    envCell(item)
                }
            }
        }
        .padding(14)
        .background(theme.studioCardFill, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(theme.studioCardBorder, lineWidth: 0.8))
    }

    private func envCell(_ item: PortalEnvCheckItem) -> some View {
        let tint = severityColor(item.status)
        return HStack(alignment: .top, spacing: 9) {
            Circle()
                .fill(tint)
                .frame(width: 8, height: 8)
                .padding(.top, 4)

            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(item.title)
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(theme.primaryText)
                    Spacer(minLength: 4)
                    Text(item.summary)
                        .font(.system(size: 11, weight: .medium, design: .monospaced))
                        .foregroundStyle(tint)
                        .lineLimit(1)
                }
                if !item.detail.isEmpty {
                    Text(item.detail)
                        .font(.system(size: 10.5))
                        .foregroundStyle(theme.secondaryText)
                        .lineLimit(1)
                }
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .frame(maxWidth: .infinity, minHeight: 46, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(colorScheme == .dark ? Color.white.opacity(0.035) : Color.black.opacity(0.025))
                .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(tint.opacity(0.22), lineWidth: 0.7))
        )
    }

    // MARK: - 区块 2：连接过程诊断

    private var traceSection: some View {
        VStack(alignment: .leading, spacing: 11) {
            HStack(spacing: 8) {
                Text("连接过程诊断")
                    .font(.system(size: 13.5, weight: .bold, design: .rounded))

                Spacer()

                if diagManager.isTracing {
                    Text("剩余 \(diagManager.remainingSeconds)s")
                        .font(.system(size: 11, weight: .bold, design: .monospaced))
                        .foregroundStyle(Color.blue)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .background(Capsule().fill(Color.blue.opacity(0.12)))
                }

                Button {
                    if diagManager.isTracing {
                        diagManager.stopTrace(manager: pluginManager, userInitiated: true)
                    } else {
                        diagManager.startTrace(manager: pluginManager)
                    }
                } label: {
                    HStack(spacing: 5) {
                        Image(systemName: diagManager.isTracing ? "stop.fill" : "play.fill")
                            .font(.system(size: 10.5, weight: .bold))
                        Text(diagManager.isTracing ? "停止诊断" : "开始诊断")
                            .font(.system(size: 12, weight: .semibold, design: .rounded))
                    }
                    .foregroundStyle(Color.white)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 6)
                    .background(Capsule().fill(diagManager.isTracing ? Color.red.opacity(0.85) : Color.blue))
                }
                .buttonStyle(.plain)
                .pointingHandOnHover()
                .disabled(!diagManager.isTracing && (pluginManager.isStreamActive || pluginManager.isStopping))
                .opacity((!diagManager.isTracing && (pluginManager.isStreamActive || pluginManager.isStopping)) ? 0.45 : 1.0)
            }

            if pluginManager.isStreamActive && !diagManager.isTracing {
                Text("当前正在串流，请先断开 PS Portal 再开始诊断。")
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundStyle(Color.orange)
            } else if let statusMsg = diagManager.traceStatusMessage {
                Text(statusMsg)
                    .font(.system(size: 11.5))
                    .foregroundStyle(Color.orange)
            } else {
                Text("点击开始后，请在 PS Portal 断开并重新连接一次 PS5。")
                    .font(.system(size: 11.5))
                    .foregroundStyle(theme.secondaryText)
            }

            if diagManager.isTracing {
                let remainingRatio = min(max(Double(diagManager.remainingSeconds) / Double(max(diagManager.totalWindowSeconds, 1)), 0), 1)
                ProgressView(value: remainingRatio)
                    .tint(Color.blue)
                    .animation(.linear(duration: 0.9), value: diagManager.remainingSeconds)
            }

            // 6 步状态格
            HStack(spacing: 6) {
                ForEach(diagManager.traceSteps) { step in
                    stepCell(step)
                }
            }

            if let verdict = diagManager.traceVerdict {
                verdictCard(verdict)
            }
        }
        .padding(14)
        .background(theme.studioCardFill, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(theme.studioCardBorder, lineWidth: 0.8))
    }

    private func stepCell(_ step: PortalDiagStep) -> some View {
        let tint = severityColor(step.status)
        return VStack(spacing: 4) {
            Text(step.title)
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(theme.secondaryText)
                .lineLimit(1)
            Text(step.value)
                .font(.system(size: 12.5, weight: .bold, design: .monospaced))
                .foregroundStyle(step.status == .pending ? theme.secondaryText : tint)
                .lineLimit(1)
        }
        .padding(.horizontal, 6)
        .padding(.vertical, 9)
        .frame(maxWidth: .infinity)
        .background(
            RoundedRectangle(cornerRadius: 9, style: .continuous)
                .fill(step.status == .pending
                      ? (colorScheme == .dark ? Color.white.opacity(0.03) : Color.black.opacity(0.025))
                      : tint.opacity(colorScheme == .dark ? 0.14 : 0.10))
                .overlay(
                    RoundedRectangle(cornerRadius: 9, style: .continuous)
                        .strokeBorder(step.status == .pending ? theme.studioCardBorder : tint.opacity(0.45), lineWidth: 0.8)
                )
        )
    }

    private func verdictCard(_ verdict: PortalDiagVerdict) -> some View {
        let tint = severityColor(verdict.severity)
        return VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                Image(systemName: verdict.severity == .pass ? "checkmark.circle.fill" : (verdict.severity == .warn ? "exclamationmark.triangle.fill" : "xmark.octagon.fill"))
                    .foregroundStyle(tint)
                Text(verdict.title)
                    .font(.system(size: 13, weight: .bold, design: .rounded))
                    .foregroundStyle(theme.primaryText)
                Spacer()
                if verdict.suggestSwitchTwoWay && pluginManager.relayMode != .twoWayTelemetry {
                    Button {
                        if pluginManager.isRunning {
                            pluginManager.stopRelay()
                        }
                        pluginManager.setRelayMode(.twoWayTelemetry)
                    } label: {
                        Text("切换双向验证")
                            .font(.system(size: 11.5, weight: .semibold, design: .rounded))
                            .foregroundStyle(Color.white)
                            .padding(.horizontal, 11)
                            .padding(.vertical, 5)
                            .background(Capsule().fill(Color.blue))
                    }
                    .buttonStyle(.plain)
                    .pointingHandOnHover()
                }
            }
            Text(verdict.detail)
                .font(.system(size: 11.5))
                .foregroundStyle(theme.primaryText.opacity(0.9))
            Text(verdict.suggestion)
                .font(.system(size: 11.5))
                .foregroundStyle(theme.secondaryText)
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(tint.opacity(colorScheme == .dark ? 0.13 : 0.09))
                .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(tint.opacity(0.36), lineWidth: 0.8))
        )
    }

    // MARK: - 底部导出栏

    private var footerBar: some View {
        HStack {
            Text("已自动隐藏公网 IP。")
                .font(.system(size: 11))
                .foregroundStyle(theme.secondaryText)

            if copiedNotice {
                Text("已复制到剪贴板")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(Color.green)
            }

            Spacer()

            Button {
                let report = diagManager.exportSanitizedDiagnosticReport(manager: pluginManager)
                let pb = NSPasteboard.general
                pb.clearContents()
                pb.setString(report, forType: .string)
                copiedNotice = true
                Task {
                    try? await Task.sleep(for: .seconds(2))
                    copiedNotice = false
                }
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: "doc.on.doc")
                        .font(.system(size: 11.5, weight: .semibold))
                    Text("复制诊断信息")
                        .font(.system(size: 12, weight: .semibold, design: .rounded))
                }
                .foregroundStyle(theme.primaryText)
                .padding(.horizontal, 14)
                .padding(.vertical, 7)
                .background(
                    Capsule()
                        .fill(theme.pillFill)
                        .overlay(Capsule().strokeBorder(theme.studioCardBorder, lineWidth: 0.8))
                )
            }
            .buttonStyle(.plain)
            .pointingHandOnHover()
        }
    }

    private func severityColor(_ severity: PortalDiagSeverity) -> Color {
        switch severity {
        case .pending: return .secondary
        case .active: return .blue
        case .pass: return .green
        case .warn: return .orange
        case .fail: return .red
        }
    }
}
