//
//  PenumbraToolbox.swift
//  Penumbra — semi-jailbreak control panel
//
//  The SwiftUI toolbox that replaces the legacy tab UI as the primary
//  entry point. Each tool row opens the existing UIKit screen through
//  PenumbraToolboxBridge until that screen is rebuilt in SwiftUI.
//

import SwiftUI
import UIKit

// MARK: - Tool catalog

enum PenumbraTool: String, CaseIterable, Identifiable {
    case files
    case processes
    case cleaner
    case sysinfo
    case daemons
    case tools

    var id: String { rawValue }

    var title: String {
        switch self {
        case .files:     return PenumbraL10n.t("File Browser", "文件浏览器")
        case .processes: return PenumbraL10n.t("Process Viewer", "进程查看器")
        case .cleaner:   return PenumbraL10n.t("Cache Cleaner", "缓存清理")
        case .sysinfo:   return PenumbraL10n.t("System Info", "系统信息")
        case .daemons:   return PenumbraL10n.t("Daemons", "守护进程")
        case .tools:   return PenumbraL10n.t("Tools", "工具")
        }
    }

    var subtitle: String {
        switch self {
        case .files:
            return PenumbraL10n.t("Browse the device filesystem",
                                  "浏览设备文件系统")
        case .processes:
            return PenumbraL10n.t("Inspect running processes",
                                  "查看当前运行的进程")
        case .cleaner:
            return PenumbraL10n.t("Clear app caches and leftovers",
                                  "清理 App 缓存与残留")
        case .sysinfo:
            return PenumbraL10n.t("Kernel, battery and device details",
                                  "内核、电池与设备信息")
        case .daemons:
            return PenumbraL10n.t("Enable or disable launchd services",
                                  "启用或停用 launchd 服务")
        case .tools:
            return PenumbraL10n.t("Repair, repack, profiles, packages, backups",
                                  "修复、重打包、配置、软件包、备份")
        }
    }

    var symbol: String {
        switch self {
        case .files:     return "folder.fill"
        case .processes: return "cpu"
        case .cleaner:   return "sparkles"
        case .sysinfo:   return "info.circle.fill"
        case .daemons:   return "gearshape.2.fill"
        case .tools:   return "wrench.and.screwdriver.fill"
        }
    }
}

// MARK: - Advanced (compatibility) presentation

struct PenumbraLegacyPresentation: Identifiable {
    let id = UUID()
    let controller: UIViewController
}

// MARK: - Toolbox view

struct PenumbraToolboxView: View {
    @Environment(\.dismiss) private var dismiss
    @State private var presentedTool: PenumbraTool?
    @State private var legacyPresentation: PenumbraLegacyPresentation?
    @State private var legacyAvailable = false

    var body: some View {
        ZStack {
            PenumbraBackdrop()
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    header
                    sectionLabel("TOOLS", "工具")
                    VStack(spacing: 10) {
                        ForEach(PenumbraTool.allCases) { tool in
                            toolRow(tool)
                        }
                    }
                    if legacyAvailable {
                        sectionLabel("LEGACY", "兼容")
                        advancedRow
                    }
                    footnote
                }
                .padding(.horizontal, 20)
                .padding(.top, 26)
                .padding(.bottom, 36)
            }
        }
        .preferredColorScheme(.dark)
        .environment(\.layoutDirection, PenumbraL10n.isRTL ? .rightToLeft : .leftToRight)
        .onAppear {
            legacyAvailable = PenumbraToolboxBridge.legacyRootViewController() != nil
        }
        .fullScreenCover(item: $presentedTool) { tool in
            PenumbraToolCover(tool: tool)
        }
        .fullScreenCover(item: $legacyPresentation) { item in
            PenumbraToolHost(legacyController: item.controller)
        }
    }

    private var header: some View {
        HStack(alignment: .top) {
            VStack(alignment: .leading, spacing: 7) {
                Text("TOOLBOX")
                    .font(.system(size: 13, weight: .semibold, design: .monospaced))
                    .tracking(6)
                    .foregroundStyle(penumbraAccent)
                Text(PenumbraL10n.t("Kernel tools · activate first",
                                    "内核工具 · 需先一键启用"))
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(.white.opacity(0.42))
            }
            Spacer()
            Button(action: { dismiss() }) {
                Image(systemName: "xmark")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.7))
                    .frame(width: 34, height: 34)
                    .background(Circle().fill(penumbraCard))
                    .overlay(Circle().stroke(penumbraHairline, lineWidth: 1))
            }
            .buttonStyle(.plain)
            .accessibilityLabel(PenumbraL10n.t("Close", "关闭"))
        }
    }

    private func sectionLabel(_ en: String, _ zh: String) -> some View {
        Text(PenumbraL10n.t(en, zh))
            .font(.system(size: 10, weight: .semibold, design: .monospaced))
            .tracking(2)
            .foregroundStyle(.white.opacity(0.32))
            .padding(.top, 4)
    }

    private func toolRow(_ tool: PenumbraTool) -> some View {
        rowButton(
            title: tool.title,
            subtitle: tool.subtitle,
            symbol: tool.symbol,
            tint: penumbraAccent
        ) {
            UIImpactFeedbackGenerator(style: .light).impactOccurred()
            presentedTool = tool
        }
    }

    private var advancedRow: some View {
        rowButton(
            title: PenumbraL10n.t("Advanced (compatibility)", "高级（兼容）"),
            subtitle: PenumbraL10n.t("Installer, packages, sources, settings, log",
                                    "安装器、软件包、源、设置、日志"),
            symbol: "square.stack.3d.up.fill",
            tint: .white.opacity(0.72)
        ) {
            guard let legacy = PenumbraToolboxBridge.legacyRootViewController() else { return }
            UIImpactFeedbackGenerator(style: .light).impactOccurred()
            legacyPresentation = PenumbraLegacyPresentation(controller: legacy)
        }
    }

    private func rowButton(title: String, subtitle: String, symbol: String,
                           tint: Color,
                           action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 14) {
                ZStack {
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .fill(tint.opacity(0.13))
                    Image(systemName: symbol)
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundStyle(tint)
                }
                .frame(width: 40, height: 40)

                VStack(alignment: .leading, spacing: 3) {
                    Text(title)
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(.white.opacity(0.92))
                    Text(subtitle)
                        .font(.system(size: 12))
                        .foregroundStyle(.white.opacity(0.42))
                        .multilineTextAlignment(.leading)
                }
                Spacer(minLength: 8)
                Image(systemName: "chevron.right")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.28))
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 13)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 18, style: .continuous).fill(penumbraCard))
            .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous)
                .stroke(penumbraHairline, lineWidth: 1))
            .contentShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
        }
        .buttonStyle(.plain)
    }

    private var footnote: some View {
        Text(PenumbraL10n.t("Tools open the existing implementations for now.",
                            "工具暂时沿用现有实现，后续逐屏换成 SwiftUI。"))
            .font(.system(size: 11))
            .foregroundStyle(.white.opacity(0.28))
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.top, 6)
    }
}

// MARK: - Tool cover with a SwiftUI-owned close bar

/// Hosts a tool screen with a "Done" bar drawn by SwiftUI below it.
///
/// The bar lives outside the UIKit hierarchy, so a tool screen that rewrites
/// `navigationItem.leftBarButtonItem` on every refresh (Daemons replaces it
/// with Discard / nil) cannot take the way out away from the user. Dismissal
/// also goes through SwiftUI's own `dismiss` instead of relying on a child
/// controller forwarding `dismiss` to the presented cover.
struct PenumbraToolCover: View {
    let tool: PenumbraTool
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(spacing: 0) {
            PenumbraToolHost(tool: tool)
            closeBar
        }
        .background(penumbraCanvas.ignoresSafeArea())
        .preferredColorScheme(.dark)
        .environment(\.layoutDirection, PenumbraL10n.isRTL ? .rightToLeft : .leftToRight)
    }

    private var closeBar: some View {
        VStack(spacing: 0) {
            Rectangle()
                .fill(penumbraHairline)
                .frame(height: 1)
            Button {
                UIImpactFeedbackGenerator(style: .light).impactOccurred()
                dismiss()
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: "checkmark")
                        .font(.system(size: 12, weight: .bold))
                    Text(PenumbraL10n.t("Done", "完成"))
                        .font(.system(size: 15, weight: .semibold))
                }
                .foregroundStyle(Color.black)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 13)
                .background(Capsule(style: .continuous).fill(penumbraAccent))
                .padding(.horizontal, 20)
                .padding(.vertical, 10)
            }
            .buttonStyle(.plain)
            .accessibilityLabel(PenumbraL10n.t("Done", "完成"))
        }
        .background(penumbraCanvas)
    }
}

// MARK: - Embedded UIKit tool host

/// Presents a tool screen (or the compatibility tab UI) inside its own
/// navigation controller. The tool's own pushes keep working because it is
/// the root of this navigation stack; leaving the screen is handled by
/// PenumbraToolCover's bottom bar (tools) or MainTabBarController's Done
/// buttons (legacy tab UI).
struct PenumbraToolHost: UIViewControllerRepresentable {
    let tool: PenumbraTool?
    let legacyController: UIViewController?

    init(tool: PenumbraTool) {
        self.tool = tool
        self.legacyController = nil
    }

    init(legacyController: UIViewController) {
        self.tool = nil
        self.legacyController = legacyController
    }

    func makeUIViewController(context: Context) -> UIViewController {
        let root: UIViewController?
        if let tool = tool {
            root = PenumbraToolboxBridge.makeToolViewController(forIdentifier: tool.rawValue)
        } else {
            root = legacyController
        }
        guard let root = root else { return UIViewController() }

        if let legacy = legacyController {
            legacy.title = PenumbraL10n.t("Advanced (compatibility)", "高级（兼容）")
        }

        let nav = UINavigationController(rootViewController: root)
        nav.navigationBar.barStyle = .black
        nav.navigationBar.tintColor = UIColor(penumbraAccent)
        if legacyController != nil {
            // The legacy tab UI brings its own tab bar and per-tab navigation
            // bars, so hide this outer bar instead of stacking two of them.
            nav.setNavigationBarHidden(true, animated: false)
        }

        root.loadViewIfNeeded()
        if legacyController != nil {
            // The legacy tab UI has its own tab bar and per-tab navigation
            // bars, so the close button is installed by MainTabBarController
            // on each tab's navigation bar instead of the outer one.
            PenumbraToolboxBridge.setCloseToolboxHandler({ [weak nav] in
                nav?.dismiss(animated: true)
            }, onLegacyRootViewController: root)
        }
        return nav
    }

    func updateUIViewController(_ uiViewController: UIViewController, context: Context) {}
}
