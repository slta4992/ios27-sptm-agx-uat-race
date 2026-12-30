//
//  PenumbraHome.swift
//  Penumbra — semi-jailbreak control panel
//
//  A rebuild of the semi-jailbreak home screen: eclipse-toned dark canvas,
//  one accent (amber), a state dial, a metric grid and a live console.
//  All behaviour stays in PenumbraManager / kexploit / embedded Terminus.
//

import SwiftUI
import UIKit
import Combine

@objc(PenumbraHomeHost)
final class PenumbraHomeHost: NSObject {
    @objc static func makeViewController() -> UIViewController {
        let host = UIHostingController(rootView: PenumbraHomeView())
        host.view.backgroundColor = UIColor.black
        host.modalPresentationStyle = .fullScreen
        return host
    }
}

// MARK: - Copy (English / Arabic / Simplified Chinese)

enum PenumbraL10n {
    /// Active pack, following Settings → Language the same way the rest of the
    /// app does (CyanideLanguage owns the preference and the RTL flag).
    static var code: String { CyanideLanguageCurrentCode() }

    static let isChinese: Bool = { code.hasPrefix("zh") }()
    static let isArabic: Bool = { code.hasPrefix("ar") }()
    static let isRTL: Bool = { CyanideLanguageIsRTL() }()

    /// English is the source language. Arabic and Chinese come from the packs,
    /// so a missing entry is visible here and blocked by the CI localization
    /// guard before a build can ship.
    static func t(_ en: String, _ zh: String) -> String {
        if isChinese { return zh }
        if isArabic { return CyanideLocalized(en) ?? en }
        return en
    }
}

// MARK: - Palette

let penumbraAccent = Color(red: 0.96, green: 0.72, blue: 0.36)
let penumbraDanger = Color(red: 0.96, green: 0.45, blue: 0.42)
let penumbraCanvas = Color(red: 0.031, green: 0.036, blue: 0.047)
let penumbraCard = Color.white.opacity(0.045)
let penumbraHairline = Color.white.opacity(0.075)

// MARK: - Model

final class PenumbraModel: ObservableObject {
    @Published var active = false
    @Published var busy = false
    @Published var vulnerable = true
    @Published var machine = "—"
    @Published var build = "—"
    @Published var hasProfile = false
    @Published var kernelBase = "—"
    @Published var kernelSlide = "—"
    @Published var autoActivate = false
    @Published var lines: [String] = []

    init() {
        refresh()
    }

    func refresh() {
        machine = PenumbraManager.machineIdentifier()
        build = PenumbraManager.osBuild()
        vulnerable = PenumbraManager.isVulnerableIOS()
        hasProfile = PenumbraManager.matchedProfile() != nil
        active = PenumbraManager.isActivated()
        kernelBase = PenumbraManager.kernelBaseText()
        kernelSlide = PenumbraManager.kernelSlideText()
        autoActivate = PenumbraManager.autoActivate()
    }

    func append(_ text: String) {
        for part in text.split(separator: "\n", omittingEmptySubsequences: false) {
            let raw = String(part)
            guard !raw.isEmpty else { continue }
            // Console lines come from the panel (already translated), the
            // manager and the kernel backend (English source). Route every
            // line through the active pack so the log is never mixed-language.
            let s = PenumbraL10n.code == "en" ? raw : (CyanideLocalized(raw) ?? raw)
            if !s.isEmpty { lines.append(s) }
        }
        if lines.count > 120 { lines.removeFirst(lines.count - 120) }
    }

    func activate() {
        guard !busy else { return }
        busy = true
        UIImpactFeedbackGenerator(style: .medium).impactOccurred()
        append(PenumbraL10n.t("Requesting kernel access…", "正在请求内核访问…"))
        PenumbraManager.activate(progress: { [weak self] line in
            DispatchQueue.main.async { self?.append(line) }
        }, completion: { [weak self] ok, message in
            DispatchQueue.main.async {
                guard let self = self else { return }
                self.busy = false
                self.append(message)
                self.refresh()
                if ok {
                    self.append(PenumbraL10n.t("Kernel access ready.", "内核访问已就绪。"))
                }
                UINotificationFeedbackGenerator()
                    .notificationOccurred(ok ? .success : .error)
            }
        })
    }

    func inject() {
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        PenumbraManager.applyInjection(completion: { [weak self] message in
            DispatchQueue.main.async { self?.append(message) }
        })
    }

    func deactivate() {
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        PenumbraManager.deactivate()
        append(PenumbraL10n.t("Closing the semi-jailbreak session…",
                              "正在关闭半越狱会话…"))
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { [weak self] in
            guard let self = self else { return }
            self.refresh()
            self.append(PenumbraL10n.t(
                "Session closed. Reboot to fully restore.",
                "已关闭（如需完全恢复请重启设备）。"))
        }
    }

    func setAuto(_ on: Bool) {
        autoActivate = on
        PenumbraManager.setAutoActivate(on)
    }
}

// MARK: - Background

struct PenumbraBackdrop: View {
    var body: some View {
        ZStack {
            penumbraCanvas.ignoresSafeArea()
            RadialGradient(
                gradient: Gradient(colors: [
                    penumbraAccent.opacity(0.16), penumbraAccent.opacity(0.03),
                    Color.clear,
                ]),
                center: UnitPoint(x: 0.5, y: 0.16),
                startRadius: 0,
                endRadius: 420
            )
            .ignoresSafeArea()
        }
    }
}

// MARK: - State dial

struct PenumbraStateDial: View {
    let active: Bool
    let busy: Bool

    var body: some View {
        ZStack {
            Circle()
                .stroke(Color.white.opacity(0.06), lineWidth: 2)
                .frame(width: 188, height: 188)

            Circle()
                .trim(from: 0, to: active ? 1 : 0.22)
                .stroke(
                    AngularGradient(
                        gradient: Gradient(colors: active
                            ? [penumbraAccent, penumbraAccent.opacity(0.35), penumbraAccent]
                            : [Color.white.opacity(0.22), Color.white.opacity(0.05), Color.white.opacity(0.22)]),
                        center: .center
                    ),
                    style: StrokeStyle(lineWidth: 6, lineCap: .round)
                )
                .rotationEffect(.degrees(-90))
                .frame(width: 188, height: 188)
                .shadow(color: active ? penumbraAccent.opacity(0.55) : .clear, radius: 18)

            VStack(spacing: 10) {
                Image(systemName: active ? "lock.open.fill" : (busy ? "hourglass" : "lock.fill"))
                    .font(.system(size: 32, weight: .semibold))
                    .foregroundStyle(active ? penumbraAccent : Color.white.opacity(0.55))
                Text(stateLabel)
                    .font(.system(size: 12, weight: .bold, design: .monospaced))
                    .tracking(3)
                    .foregroundStyle(active ? penumbraAccent : Color.white.opacity(0.45))
            }
        }
        .animation(.spring(response: 0.5, dampingFraction: 0.72), value: active)
        .animation(.spring(response: 0.4, dampingFraction: 0.8), value: busy)
    }

    private var stateLabel: String {
        if busy { return PenumbraL10n.t("WORKING", "进行中") }
        return active ? PenumbraL10n.t("ACTIVE", "已激活")
                      : PenumbraL10n.t("IDLE", "未激活")
    }
}

// MARK: - Metric tile

struct PenumbraMetricTile: View {
    let label: String
    let value: String
    var mono: Bool = false

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(label.uppercased())
                .font(.system(size: 10, weight: .semibold, design: .monospaced))
                .tracking(1.6)
                .foregroundStyle(.white.opacity(0.35))
            Text(value)
                .font(mono
                    ? .system(size: 13, weight: .medium, design: .monospaced)
                    : .system(size: 15, weight: .semibold))
                .foregroundStyle(.white.opacity(0.9))
                .lineLimit(1)
                .minimumScaleFactor(0.6)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 14)
        .padding(.vertical, 13)
        .background(RoundedRectangle(cornerRadius: 18, style: .continuous).fill(penumbraCard))
        .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).stroke(penumbraHairline, lineWidth: 1))
    }
}

// MARK: - Small action button

struct PenumbraSmallButton: View {
    let title: String
    let systemImage: String
    var tint: Color = .white.opacity(0.85)
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 7) {
                Image(systemName: systemImage).font(.system(size: 13, weight: .semibold))
                Text(title).font(.system(size: 14, weight: .semibold))
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 13)
            .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(penumbraCard))
            .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).stroke(penumbraHairline, lineWidth: 1))
            .foregroundStyle(tint)
        }
        .buttonStyle(.plain)
    }
}

// MARK: - Home view

struct PenumbraHomeView: View {
    @StateObject private var model = PenumbraModel()
    @State private var showToolbox = false

    var body: some View {
        ZStack {
            PenumbraBackdrop()
            ScrollView {
                VStack(spacing: 22) {
                    header
                    PenumbraStateDial(active: model.active, busy: model.busy)
                    statusLine
                    metrics
                    actions
                    console
                    footer
                }
                .padding(.horizontal, 20)
                .padding(.top, 28)
                .padding(.bottom, 36)
            }
        }
        .preferredColorScheme(.dark)
        .environment(\.layoutDirection, PenumbraL10n.isRTL ? .rightToLeft : .leftToRight)
        .fullScreenCover(isPresented: $showToolbox) {
            PenumbraToolboxView()
        }
        .onReceive(NotificationCenter.default.publisher(
            for: NSNotification.Name.PenumbraManagerAutoActivateDidFinish)) { note in
            if let message = note.userInfo?["message"] as? String, !message.isEmpty {
                model.append(message)
            }
            model.refresh()
        }
    }

    private var header: some View {
        VStack(spacing: 9) {
            Text("PENUMBRA")
                .font(.system(size: 13, weight: .semibold, design: .monospaced))
                .tracking(7)
                .foregroundStyle(penumbraAccent)
            Text(PenumbraL10n.t("Semi-jailbreak · iOS 27.0 – 27.2.1",
                                "半越狱 · iOS 27.0 – 27.2.1"))
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(.white.opacity(0.42))
        }
    }

    private var statusLine: some View {
        Text(statusText)
            .font(.system(size: 14, weight: .medium))
            .foregroundStyle(statusColor)
            .multilineTextAlignment(.center)
            .frame(maxWidth: .infinity)
    }

    private var statusText: String {
        if model.busy {
            return PenumbraL10n.t("Initialising the ANE kernel primitive…",
                                  "正在初始化 ANE 内核原语…")
        }
        if model.active {
            return PenumbraL10n.t("Active · kernel R/W available · gone after reboot",
                                  "已激活 · 内核 R/W 可用 · 重启后失效")
        }
        if !model.vulnerable {
            return PenumbraL10n.t("Unsupported system (fixed in iOS 27.3+)",
                                  "系统不受支持（iOS 27.3+ 已修复）")
        }
        if !model.hasProfile {
            return PenumbraL10n.t("No exact profile for this device / build",
                                  "缺少当前机型 / build 的精确 profile")
        }
        return PenumbraL10n.t("Idle · tap Activate to start",
                              "未激活 · 点击「一键启用」开始")
    }

    private var statusColor: Color {
        if model.active { return penumbraAccent }
        if model.busy { return .white.opacity(0.75) }
        if !model.vulnerable { return penumbraDanger }
        if !model.hasProfile { return Color(red: 0.95, green: 0.62, blue: 0.3) }
        return .white.opacity(0.55)
    }

    private var metrics: some View {
        LazyVGrid(columns: [
            GridItem(.flexible(), spacing: 12),
            GridItem(.flexible(), spacing: 12),
        ], spacing: 12) {
            PenumbraMetricTile(label: PenumbraL10n.t("Device", "设备"),
                               value: model.machine)
            PenumbraMetricTile(label: "Build", value: model.build)
            PenumbraMetricTile(label: "Profile",
                               value: model.hasProfile
                                   ? PenumbraL10n.t("matched", "命中")
                                   : PenumbraL10n.t("missing", "未命中"))
            PenumbraMetricTile(label: PenumbraL10n.t("Window", "漏洞窗口"),
                               value: model.vulnerable ? "27.0–27.2.1"
                                   : PenumbraL10n.t("unsupported", "不支持"))
            PenumbraMetricTile(label: "kernel_base", value: model.kernelBase, mono: true)
            PenumbraMetricTile(label: "kernel_slide", value: model.kernelSlide, mono: true)
        }
    }

    private var actions: some View {
        VStack(spacing: 12) {
            Button(action: { model.activate() }) {
                HStack(spacing: 10) {
                    if model.busy {
                        ProgressView().progressViewStyle(.circular).tint(.black)
                    }
                    Text(primaryTitle)
                        .font(.system(size: 17, weight: .semibold))
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 17)
                .background(
                    Capsule(style: .continuous)
                        .fill(model.active ? penumbraAccent.opacity(0.22) : penumbraAccent)
                )
                .overlay(
                    Capsule(style: .continuous)
                        .stroke(penumbraAccent.opacity(model.active ? 0.6 : 0), lineWidth: 1)
                )
                .foregroundStyle(model.active ? penumbraAccent : Color.black)
            }
            .buttonStyle(.plain)
            .disabled(model.busy)

            HStack(spacing: 12) {
                PenumbraSmallButton(title: PenumbraL10n.t("Inject", "应用注入"),
                                    systemImage: "sparkles") { model.inject() }
                PenumbraSmallButton(title: PenumbraL10n.t("Deactivate", "关闭会话"),
                                    systemImage: "power",
                                    tint: penumbraDanger) { model.deactivate() }
            }

            HStack {
                Text(PenumbraL10n.t("Auto-activate on launch", "启动时自动激活"))
                    .font(.system(size: 14))
                    .foregroundStyle(.white.opacity(0.7))
                Spacer()
                Toggle("", isOn: Binding(get: { model.autoActivate },
                                         set: { model.setAuto($0) }))
                    .labelsHidden()
                    .tint(penumbraAccent)
            }
            .padding(.horizontal, 4)
            .padding(.top, 2)
        }
    }

    private var primaryTitle: String {
        if model.busy { return PenumbraL10n.t("Working…", "正在激活…") }
        if model.active { return PenumbraL10n.t("Re-activate", "重新激活") }
        return PenumbraL10n.t("Activate", "一键启用")
    }

    private var console: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(PenumbraL10n.t("CONSOLE", "控制台"))
                .font(.system(size: 10, weight: .semibold, design: .monospaced))
                .tracking(2)
                .foregroundStyle(.white.opacity(0.32))
            ScrollViewReader { proxy in
                ScrollView {
                    VStack(alignment: .leading, spacing: 3) {
                        if model.lines.isEmpty {
                            Text(PenumbraL10n.t("No output yet.", "暂无输出。"))
                                .font(.system(size: 11, design: .monospaced))
                                .foregroundStyle(.white.opacity(0.3))
                        }
                        ForEach(Array(model.lines.enumerated()), id: \.offset) { index, line in
                            Text(line)
                                .font(.system(size: 11, design: .monospaced))
                                .foregroundStyle(.white.opacity(0.72))
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .id(index)
                        }
                    }
                    .padding(.trailing, 3)
                }
                .frame(height: 190)
                .onChange(of: model.lines.count) { _ in
                    if let last = model.lines.indices.last {
                        proxy.scrollTo(last, anchor: .bottom)
                    }
                }
            }
        }
        .padding(14)
        .background(RoundedRectangle(cornerRadius: 18, style: .continuous).fill(penumbraCard))
        .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).stroke(penumbraHairline, lineWidth: 1))
    }

    private func openToolbox() {
        showToolbox = true
    }

    private var footer: some View {
        Button(action: openToolbox) {
            HStack(spacing: 6) {
                Text(PenumbraL10n.t("Open toolbox", "进入工具箱"))
                Image(systemName: "chevron.right").font(.system(size: 12, weight: .semibold))
            }
            .font(.system(size: 14, weight: .medium))
            .foregroundStyle(.white.opacity(0.7))
            .frame(maxWidth: .infinity)
            .padding(.vertical, 13)
        }
        .buttonStyle(.plain)
    }
}
