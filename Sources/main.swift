import SwiftUI
import AppKit
import Combine

let dataDir = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".mac-agent-quota")

// MARK: - Widget Configuration

enum WidgetSize: String, CaseIterable, Identifiable {
    case small
    case medium
    case large

    var id: String { rawValue }

    /// 严格对齐 macOS 15 (Sequoia) 官方小组件标准尺寸（1x 逻辑像素 pt）
    var dimensions: CGSize {
        switch self {
        case .small:  return CGSize(width: 170, height: 170)
        case .medium: return CGSize(width: 364, height: 170)
        case .large:  return CGSize(width: 364, height: 382)
        }
    }

    var menuTitle: String {
        switch self {
        case .small:  return "小号 (170 × 170)"
        case .medium: return "中号 (364 × 170)"
        case .large:  return "大号 (364 × 382)"
        }
    }
}

enum AppearanceMode: String, CaseIterable, Identifiable {
    case system
    case light
    case dark

    var id: String { rawValue }

    var menuTitle: String {
        switch self {
        case .system: return "跟随系统"
        case .light:  return "浅色模式"
        case .dark:   return "深色模式"
        }
    }

    var nsAppearance: NSAppearance? {
        switch self {
        case .system: return nil
        case .light:  return NSAppearance(named: .aqua)
        case .dark:   return NSAppearance(named: .darkAqua)
        }
    }
}

enum ProviderKind: String {
    case codex
    case antigravity

    var symbol: String {
        switch self {
        case .codex:       return "chevron.left.forwardslash.chevron.right"
        case .antigravity: return "sparkles"
        }
    }

    var shortName: String {
        switch self {
        case .codex:       return "Codex"
        case .antigravity: return "Gemini"
        }
    }

    func accentColor(for scheme: ColorScheme) -> Color {
        switch (self, scheme) {
        case (.antigravity, .light):
            return Color(red: 0.00, green: 0.48, blue: 1.00) // Apple System Blue
        case (.antigravity, .dark):
            return Color(red: 0.25, green: 0.61, blue: 1.00) // Apple Dark System Blue
        case (.codex, .light):
            return Color(red: 0.25, green: 0.29, blue: 0.36) // Space Titanium Graphite
        case (.codex, .dark):
            return Color(red: 0.83, green: 0.87, blue: 0.93) // Natural Titanium Silver
        @unknown default:
            return Color.accentColor
        }
    }
}

enum StatusKind {
    case ok
    case quiet
    case warning
    case pending

    func dotColor(for scheme: ColorScheme) -> Color {
        switch (self, scheme) {
        case (.ok, .light):      return Color(red: 0.16, green: 0.72, blue: 0.34)
        case (.ok, .dark):       return Color(red: 0.19, green: 0.82, blue: 0.35)
        case (.warning, .light): return Color(red: 1.00, green: 0.23, blue: 0.19)
        case (.warning, .dark):  return Color(red: 1.00, green: 0.27, blue: 0.23)
        case (.quiet, _):        return Color.primary.opacity(0.32)
        case (.pending, _):      return Color.primary.opacity(0.32)
        @unknown default:        return Color.secondary
        }
    }
}

// MARK: - Domain Models

struct QuotaItem: Identifiable {
    let id: String
    let shortLabel: String
    let fullLabel: String
    let symbol: String
    let provider: ProviderKind
    var pct: Double? = nil
    var amount: Double? = nil
    var sub = ""
    var disabled = false

    var isLow: Bool {
        if disabled { return true }
        guard let pct else { return false }
        return pct <= 20
    }

    var value: String {
        if let pct { return "\(Int(pct.rounded()))%" }
        if let amount { return amount.formatted() }
        return "—"
    }

    func tintColor(for scheme: ColorScheme) -> Color {
        guard pct != nil || disabled else { return .clear }
        if isLow {
            return scheme == .dark
                ? Color(red: 1.00, green: 0.27, blue: 0.23)
                : Color(red: 1.00, green: 0.23, blue: 0.19)
        }
        return provider.accentColor(for: scheme)
    }
}

struct QuotaSection: Identifiable {
    var id: String { title }
    let provider: ProviderKind
    let title: String
    let status: String
    let compactStatus: String
    let statusKind: StatusKind
    let items: [QuotaItem]
}

// MARK: - Scheduling Helpers

private let queryInterval: TimeInterval = 3600
private let beijingTimeZone = TimeZone(identifier: "Asia/Shanghai")
private let sizeDefaultsKey = "MacAgentQuotaSize"
private let appearanceDefaultsKey = "MacAgentQuotaAppearance"

func automaticWindowEnd(at now: Date) -> Date? {
    guard let beijingTimeZone else { return nil }
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = beijingTimeZone
    guard (8..<22).contains(calendar.component(.hour, from: now)) else { return nil }
    return calendar.date(bySettingHour: 22, minute: 0, second: 0, of: now)
}

func scheduledQueryArguments(state: @autoclosure () -> [String: Any], now: Date) -> [String] {
    guard let end = automaticWindowEnd(at: now) else { return [] }
    let attempts = state()
    let due = ["agy", "codex"].flatMap { provider -> [String] in
        let previous = attempts[provider] as? [String: Any]
        let checked = (previous?["checked"] as? Double).flatMap { $0.isFinite ? $0 : nil } ?? 0
        guard now.timeIntervalSince1970 - checked >= queryInterval else { return [] }
        return ["--due", provider, String(checked)]
    }
    return due.isEmpty ? [] : ["--until", String(end.timeIntervalSince1970)] + due
}

// MARK: - View Model

final class WidgetModel: ObservableObject {
    @Published var sections: [QuotaSection] = []
    @Published var isRefreshing = false
    @Published var isQuietHours = false
    @Published var widgetSize: WidgetSize {
        didSet {
            UserDefaults.standard.set(widgetSize.rawValue, forKey: sizeDefaultsKey)
        }
    }
    @Published var appearanceMode: AppearanceMode {
        didSet {
            UserDefaults.standard.set(appearanceMode.rawValue, forKey: appearanceDefaultsKey)
        }
    }

    private var displayTimer: Timer?
    private var fetchTimer: Timer?
    private var refreshProcess: Process?
    private var sleeping = false
    private var showingQuietHours = false

    init() {
        let savedSize = UserDefaults.standard.string(forKey: sizeDefaultsKey)
            .flatMap(WidgetSize.init(rawValue:)) ?? .medium
        let savedAppearance = UserDefaults.standard.string(forKey: appearanceDefaultsKey)
            .flatMap(AppearanceMode.init(rawValue:)) ?? .system
        self.widgetSize = savedSize
        self.appearanceMode = savedAppearance

        updateDisplay()
        startTimers()
        runFetcher()
    }

    private func startTimers() {
        displayTimer = Timer.scheduledTimer(withTimeInterval: 5, repeats: true) { [weak self] _ in
            self?.updateDisplay()
        }
        // 定时检查本机状态，查询到期时才启动 Python。
        fetchTimer = Timer.scheduledTimer(withTimeInterval: 10, repeats: true) { [weak self] _ in
            self?.runFetcher()
        }
    }

    func pauseForSleep() {
        sleeping = true
        displayTimer?.invalidate()
        fetchTimer?.invalidate()
        if let process = refreshProcess, process.isRunning {
            process.terminate()
        }
        isRefreshing = false
    }

    func resumeFromSleep() {
        guard sleeping else { return }
        sleeping = false
        startTimers()
        updateDisplay()
        runFetcher()
    }

    func runFetcher(force: Bool = false) {
        guard !sleeping, refreshProcess == nil,
              let script = Bundle.main.url(forResource: "fetcher", withExtension: "py") else { return }
        let arguments = force ? ["--force"] : scheduledQueryArguments(
            state: readJSON("query_state.json"), now: Date()
        )
        guard !arguments.isEmpty else { return }

        let process = Process()
        process.qualityOfService = .utility
        process.executableURL = URL(fileURLWithPath: "/usr/bin/python3")
        process.arguments = ["-B", script.path] + arguments
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        process.terminationHandler = { [weak self] _ in
            DispatchQueue.main.async {
                guard let self else { return }
                self.refreshProcess = nil
                self.isRefreshing = false
                guard !self.sleeping else { return }
                self.reload(quietHours: automaticWindowEnd(at: Date()) == nil)
            }
        }
        do {
            try process.run()
            refreshProcess = process
            isRefreshing = true
        } catch {
            // 保留上次的额度，下一次检查时可以重试。
            isRefreshing = false
        }
    }

    private func updateDisplay() {
        guard !sleeping else { return }
        let quietHours = automaticWindowEnd(at: Date()) == nil
        if !quietHours || !showingQuietHours {
            reload(quietHours: quietHours)
        }
    }

    private func readJSON(_ name: String) -> [String: Any] {
        guard let data = try? Data(contentsOf: dataDir.appendingPathComponent(name)),
              let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return [:] }
        return object
    }

    private func number(_ value: Any?) -> Double? {
        guard let result = value as? Double, result.isFinite else { return nil }
        return result
    }

    private func countdown(_ value: Any?) -> String {
        guard let timestamp = number(value), timestamp > 0 else { return "" }
        let remaining = Date(timeIntervalSince1970: timestamp).timeIntervalSinceNow
        if remaining <= 0 { return "待刷新" }
        let minutes = Int(ceil(remaining / 60))
        if minutes >= 1440 { return "\(minutes / 1440)天\(minutes / 60 % 24)时后" }
        if minutes >= 60 { return "\(minutes / 60)时\(minutes % 60)分后" }
        return "\(minutes)分后"
    }

    private func statusInfo(_ query: Any?, updated: Any?, quietHours: Bool) -> (full: String, compact: String, kind: StatusKind) {
        let code = (query as? [String: Any])?["status"] as? String
        let timestamp = number(updated)
        if quietHours {
            return (timestamp == nil ? "夜间暂停" : "夜间暂停 · 缓存", "夜间暂停", .quiet)
        }
        let age = timestamp.map { max(0, Date().timeIntervalSince1970 - $0) }
        if let code, code != "ok" {
            let reason: String
            switch code {
            case "missing_cli": reason = "找不到 agy"
            case "not_logged_in": reason = "未登录"
            case "no_data": reason = "暂无额度"
            case "timeout": reason = "查询超时"
            default: reason = "查询失败"
            }
            return (age == nil ? reason : "缓存 · \(reason)", reason, .warning)
        }
        guard let age else { return ("等待额度", "等待中", .pending) }
        if age < 60 { return ("刚刚更新", "刚刚", .ok) }
        let minutes = Int(age / 60)
        let elapsed = minutes >= 60 ? "\(minutes / 60) 小时前" : "\(minutes) 分钟前"
        let compact = minutes >= 60 ? "\(minutes / 60)时前" : "\(minutes)分前"
        let full = age > queryInterval + 60 ? "\(elapsed) · 缓存" : elapsed
        return (full, compact, .ok)
    }

    private func codexItems(_ cache: [String: Any]) -> [QuotaItem] {
        let specs: [(key: String, short: String, full: String)] = [
            ("five_hour", "5h", "5 小时额度"),
            ("weekly", "每周", "每周额度"),
        ]
        let items = specs.map { spec in
            let window = cache[spec.key] as? [String: Any]
            let used = number(window?["used_percentage"])
            return QuotaItem(
                id: spec.key,
                shortLabel: spec.short,
                fullLabel: spec.full,
                symbol: ProviderKind.codex.symbol,
                provider: .codex,
                pct: used.map { min(100, max(0, 100 - $0)) },
                sub: countdown(window?["resets_at"])
            )
        }
        let available = items.filter { $0.pct != nil }
        return available.isEmpty ? items : available
    }

    private func geminiItems(_ cache: [String: Any]) -> [QuotaItem] {
        let quotas = cache["quotas"] as? [[String: Any]] ?? []
        let items = quotas.compactMap { bucket -> QuotaItem? in
            // 仅展示 Gemini 模型组的配额。
            guard let id = bucket["id"] as? String, id.hasPrefix("gemini-") else { return nil }
            let kind = bucket["window"] as? String
            let shortLabel: String
            let fullLabel: String
            if kind == "weekly" || id.hasSuffix("-weekly") {
                shortLabel = "每周"
                fullLabel = "Gemini 每周"
            } else if kind == "5h" || id.hasSuffix("-5h") {
                shortLabel = "5h"
                fullLabel = "Gemini 5h"
            } else if let kind, !kind.isEmpty {
                shortLabel = kind
                fullLabel = "Gemini \(kind)"
            } else {
                shortLabel = "Gemini"
                fullLabel = "Gemini"
            }
            let disabled = bucket["disabled"] as? Bool == true
            return QuotaItem(
                id: id,
                shortLabel: shortLabel,
                fullLabel: fullLabel,
                symbol: ProviderKind.antigravity.symbol,
                provider: .antigravity,
                pct: disabled ? 0 : number(bucket["remaining_percentage"]),
                amount: number(bucket["remaining_amount"]),
                sub: disabled ? "暂不可用" : countdown(bucket["resets_at"]),
                disabled: disabled
            )
        }
        guard !items.isEmpty else {
            return [
                QuotaItem(
                    id: "pending",
                    shortLabel: "5h",
                    fullLabel: "Gemini",
                    symbol: ProviderKind.antigravity.symbol,
                    provider: .antigravity
                )
            ]
        }
        let order = ["gemini-5h": 0, "gemini-weekly": 1]
        return items.sorted { (order[$0.id] ?? 2) < (order[$1.id] ?? 2) }
    }

    private func reload(quietHours: Bool) {
        showingQuietHours = quietHours
        isQuietHours = quietHours
        let codex = readJSON("codex.json")
        let agy = readJSON("agy.json")
        let state = readJSON("query_state.json")

        let codexStatus = statusInfo(state["codex"], updated: codex["updated"], quietHours: quietHours)
        let agyStatus = statusInfo(state["agy"], updated: agy["updated"], quietHours: quietHours)

        sections = [
            QuotaSection(
                provider: .codex,
                title: "Codex",
                status: codexStatus.full,
                compactStatus: codexStatus.compact,
                statusKind: codexStatus.kind,
                items: codexItems(codex)
            ),
            QuotaSection(
                provider: .antigravity,
                title: "Antigravity",
                status: agyStatus.full,
                compactStatus: agyStatus.compact,
                statusKind: agyStatus.kind,
                items: geminiItems(agy)
            ),
        ]
    }
}

// MARK: - macOS 15 Vibrancy & Glass Surface

private enum DesignTokens {
    static let outerCornerRadius: CGFloat = 22
    static let outerPadding: CGFloat = 16
    /// 双卡片布局严格同心外边距：outerCornerRadius (22) - cardInset (10) = innerCardRadius (12)
    static let cardOuterInset: CGFloat = 10
    static let cardSpacing: CGFloat = 10
    static let innerCardRadius: CGFloat = 12
    static let gridSmall: CGFloat = 4
    static let gridMedium: CGFloat = 8
    static let gridLarge: CGFloat = 12

    static func secondaryText(_ scheme: ColorScheme) -> Color {
        Color.primary.opacity(scheme == .dark ? 0.60 : 0.56)
    }

    static func tertiaryText(_ scheme: ColorScheme) -> Color {
        Color.primary.opacity(scheme == .dark ? 0.40 : 0.40)
    }

    static func trackColor(_ scheme: ColorScheme) -> Color {
        scheme == .dark ? Color.white.opacity(0.13) : Color.black.opacity(0.08)
    }

    static func dividerColor(_ scheme: ColorScheme) -> Color {
        scheme == .dark ? Color.white.opacity(0.10) : Color.black.opacity(0.08)
    }

    static func cardFill(_ scheme: ColorScheme) -> Color {
        scheme == .dark ? Color.white.opacity(0.075) : Color.white.opacity(0.48)
    }

    static func cardBorder(_ scheme: ColorScheme) -> Color {
        scheme == .dark ? Color.white.opacity(0.10) : Color.black.opacity(0.05)
    }

    static func glassTint(_ scheme: ColorScheme) -> Color {
        scheme == .dark
            ? Color(red: 28 / 255, green: 28 / 255, blue: 31 / 255).opacity(0.46)
            : Color.white.opacity(0.26)
    }
}

struct VisualEffectBackground: NSViewRepresentable {
    var material: NSVisualEffectView.Material
    var cornerRadius: CGFloat = DesignTokens.outerCornerRadius

    func makeNSView(context: Context) -> NSVisualEffectView {
        let view = NSVisualEffectView()
        view.material = material
        view.blendingMode = .behindWindow
        view.state = .active
        view.wantsLayer = true
        view.layer?.cornerRadius = cornerRadius
        view.layer?.cornerCurve = .continuous
        view.layer?.masksToBounds = true
        view.maskImage = Self.makeMaskImage(cornerRadius: cornerRadius)
        return view
    }

    func updateNSView(_ nsView: NSVisualEffectView, context: Context) {
        if nsView.material != material {
            nsView.material = material
        }
        nsView.blendingMode = .behindWindow
        nsView.state = .active
        nsView.layer?.cornerRadius = cornerRadius
        nsView.layer?.cornerCurve = .continuous
    }

    private static func makeMaskImage(cornerRadius: CGFloat) -> NSImage {
        let edge = cornerRadius * 2 + 2
        let size = NSSize(width: edge, height: edge)
        let image = NSImage(size: size, flipped: false) { rect in
            NSColor.black.setFill()
            NSBezierPath(roundedRect: rect, xRadius: cornerRadius, yRadius: cornerRadius).fill()
            return true
        }
        image.capInsets = NSEdgeInsets(
            top: cornerRadius,
            left: cornerRadius,
            bottom: cornerRadius,
            right: cornerRadius
        )
        image.resizingMode = .stretch
        return image
    }
}

// MARK: - Shared Reusable Components

struct QuotaRingGauge: View {
    let pct: Double?
    let tint: Color
    let size: CGFloat
    let lineWidth: CGFloat
    var symbol: String? = nil
    var symbolSize: CGFloat = 13

    @Environment(\.colorScheme) private var scheme

    private var progress: CGFloat {
        guard let pct else { return 0 }
        return CGFloat(min(100, max(0, pct)) / 100)
    }

    var body: some View {
        ZStack {
            Circle()
                .stroke(DesignTokens.trackColor(scheme), lineWidth: lineWidth)
            Circle()
                .trim(from: 0, to: progress)
                .stroke(tint, style: StrokeStyle(lineWidth: lineWidth, lineCap: .round))
                .rotationEffect(.degrees(-90))
                .animation(.easeOut(duration: 0.55), value: pct)
            if let symbol {
                Image(systemName: symbol)
                    .font(.system(size: symbolSize, weight: .medium))
                    .foregroundStyle(Color.primary.opacity(0.82))
            }
        }
        .frame(width: size, height: size)
    }
}

struct QuotaProgressBar: View {
    let pct: Double?
    let tint: Color
    var height: CGFloat = 4

    @Environment(\.colorScheme) private var scheme

    private var fraction: CGFloat {
        guard let pct else { return 0 }
        return CGFloat(min(100, max(0, pct)) / 100)
    }

    var body: some View {
        GeometryReader { geo in
            ZStack(alignment: .leading) {
                Capsule()
                    .fill(DesignTokens.trackColor(scheme))
                if pct != nil {
                    Capsule()
                        .fill(tint)
                        .frame(width: max(fraction > 0 ? height : 0, geo.size.width * fraction))
                        .animation(.easeOut(duration: 0.55), value: pct)
                }
            }
        }
        .frame(height: height)
    }
}

struct RefreshActionButton: View {
    let isRefreshing: Bool
    let action: () -> Void

    @Environment(\.colorScheme) private var scheme
    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            Image(systemName: "arrow.clockwise")
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(isHovered ? Color.primary : DesignTokens.secondaryText(scheme))
                .rotationEffect(.degrees(isRefreshing ? 360 : 0))
                .animation(
                    isRefreshing
                        ? .linear(duration: 0.9).repeatForever(autoreverses: false)
                        : .default,
                    value: isRefreshing
                )
                .frame(width: 20, height: 20)
                .background(
                    Circle()
                        .fill(Color.primary.opacity(isHovered ? 0.08 : 0.001))
                )
        }
        .buttonStyle(.plain)
        .onHover { isHovered = $0 }
        .help("立即刷新")
    }
}

// MARK: - Small Widget Layout (170 × 170)

struct SmallWidgetContent: View {
    @ObservedObject var model: WidgetModel
    @Environment(\.colorScheme) private var scheme
    @State private var isHovering = false

    private var headerStatus: String {
        if model.isQuietHours { return "夜间暂停" }
        if let warning = model.sections.first(where: { $0.statusKind == .warning }) {
            return warning.compactStatus
        }
        return model.sections.first?.compactStatus ?? ""
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            // 顶部标签 (12px Semibold)
            HStack(spacing: 4) {
                Image(systemName: "gauge.with.dots.needle.33percent")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(DesignTokens.secondaryText(scheme))
                Text("额度")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(DesignTokens.secondaryText(scheme))
                Spacer(minLength: 4)
                if isHovering || model.isRefreshing {
                    RefreshActionButton(isRefreshing: model.isRefreshing) {
                        model.runFetcher(force: true)
                    }
                    .frame(height: 14)
                } else {
                    Text(headerStatus)
                        .font(.system(size: 11, weight: .regular))
                        .foregroundStyle(DesignTokens.tertiaryText(scheme))
                        .monospacedDigit()
                        .lineLimit(1)
                        .truncationMode(.tail)
                }
            }
            .frame(height: 16)

            Spacer(minLength: 8)

            // 两个核心服务纵排展示，保证至少 25% 留白与高可读性
            VStack(spacing: 0) {
                ForEach(Array(model.sections.enumerated()), id: \.element.id) { index, section in
                    if index > 0 {
                        Rectangle()
                            .fill(DesignTokens.dividerColor(scheme))
                            .frame(height: 0.5)
                            .padding(.vertical, 8)
                    }
                    SmallProviderRow(section: section)
                }
            }
        }
        .onHover { isHovering = $0 }
    }
}

private struct SmallProviderRow: View {
    let section: QuotaSection
    @Environment(\.colorScheme) private var scheme

    private var primary: QuotaItem? { section.items.first }
    private var secondary: QuotaItem? { section.items.count > 1 ? section.items[1] : nil }

    var body: some View {
        let primaryItem = primary
        let tint = primaryItem?.tintColor(for: scheme) ?? section.provider.accentColor(for: scheme)

        VStack(alignment: .leading, spacing: 4) {
            HStack(alignment: .firstTextBaseline, spacing: 4) {
                Image(systemName: section.provider.symbol)
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(section.provider.accentColor(for: scheme))
                Text(section.provider.shortName)
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(Color.primary)
                    .lineLimit(1)
                Spacer(minLength: 4)
                Text(primaryItem?.value ?? "—")
                    .font(.system(size: 22, weight: .semibold))
                    .tracking(-0.44)
                    .monospacedDigit()
                    .foregroundStyle(primaryItem?.isLow == true ? tint : Color.primary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
            }

            QuotaProgressBar(pct: primaryItem?.pct, tint: tint, height: 3.5)

            HStack(spacing: 4) {
                Text(smallPrimarySubtitle(primaryItem))
                    .font(.system(size: 11, weight: .regular))
                    .monospacedDigit()
                    .foregroundStyle(DesignTokens.secondaryText(scheme))
                    .lineLimit(1)
                    .truncationMode(.tail)
                Spacer(minLength: 4)
                if let sec = secondary {
                    let secTint = sec.tintColor(for: scheme)
                    Text("周 \(sec.value)")
                        .font(.system(size: 11, weight: .regular))
                        .monospacedDigit()
                        .foregroundStyle(sec.isLow ? secTint : DesignTokens.secondaryText(scheme))
                        .lineLimit(1)
                        .layoutPriority(1)
                }
            }
        }
    }

    private func smallPrimarySubtitle(_ item: QuotaItem?) -> String {
        guard let item else { return section.compactStatus }
        if !item.sub.isEmpty {
            return "\(item.shortLabel) · \(item.sub)"
        }
        return item.shortLabel
    }
}

// MARK: - Medium Widget Layout (364 × 170)

struct MediumWidgetContent: View {
    @ObservedObject var model: WidgetModel

    var body: some View {
        HStack(spacing: DesignTokens.cardSpacing) {
            ForEach(Array(model.sections.enumerated()), id: \.element.id) { index, section in
                MediumProviderCard(
                    section: section,
                    isRefreshing: model.isRefreshing,
                    showRefreshOnHover: index == model.sections.count - 1,
                    onRefresh: { model.runFetcher(force: true) }
                )
            }
        }
    }
}

private struct MediumProviderCard: View {
    let section: QuotaSection
    let isRefreshing: Bool
    let showRefreshOnHover: Bool
    let onRefresh: () -> Void

    @Environment(\.colorScheme) private var scheme
    @State private var isHovered = false

    private var primary: QuotaItem? { section.items.first }
    private var secondary: QuotaItem? { section.items.count > 1 ? section.items[1] : nil }

    var body: some View {
        let primaryItem = primary
        let primaryTint = primaryItem?.tintColor(for: scheme) ?? section.provider.accentColor(for: scheme)

        VStack(alignment: .leading, spacing: 0) {
            // 卡片顶部：图标 + 服务标题 + 状态/刷新
            HStack(spacing: 4) {
                Image(systemName: section.provider.symbol)
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(section.provider.accentColor(for: scheme))
                Text(section.provider.shortName)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(Color.primary)
                    .lineLimit(1)
                    .layoutPriority(1)
                Spacer(minLength: 4)
                if showRefreshOnHover && (isHovered || isRefreshing) {
                    RefreshActionButton(isRefreshing: isRefreshing, action: onRefresh)
                        .frame(height: 16)
                } else {
                    HStack(spacing: 4) {
                        Circle()
                            .fill(section.statusKind.dotColor(for: scheme))
                            .frame(width: 5, height: 5)
                        Text(section.compactStatus)
                            .font(.system(size: 11, weight: .regular))
                            .monospacedDigit()
                            .foregroundStyle(
                                section.statusKind == .warning
                                    ? section.statusKind.dotColor(for: scheme)
                                    : DesignTokens.secondaryText(scheme)
                            )
                            .lineLimit(1)
                            .truncationMode(.tail)
                    }
                }
            }
            .frame(height: 16)

            Spacer(minLength: 5)

            // 核心大数值 (28px Medium, -0.02em) + 迷你圆环，下方通栏倒计时避免截断
            VStack(alignment: .leading, spacing: 2) {
                HStack(alignment: .center, spacing: 8) {
                    Text(primaryItem?.value ?? "—")
                        .font(.system(size: 28, weight: .medium))
                        .tracking(-0.56)
                        .monospacedDigit()
                        .foregroundStyle(primaryItem?.isLow == true ? primaryTint : Color.primary)
                        .lineLimit(1)
                        .minimumScaleFactor(0.75)

                    Spacer(minLength: 4)

                    QuotaRingGauge(
                        pct: primaryItem?.pct,
                        tint: primaryTint,
                        size: 32,
                        lineWidth: 3.8
                    )
                }

                Text(primaryMetaText(primaryItem))
                    .font(.system(size: 11, weight: .regular))
                    .monospacedDigit()
                    .foregroundStyle(DesignTokens.secondaryText(scheme))
                    .lineLimit(1)
                    .truncationMode(.tail)
            }

            Spacer(minLength: 7)

            // 次级窗口：左标题 + 右对齐等宽数值 + 胶囊进度条
            if let sec = secondary {
                let secTint = sec.tintColor(for: scheme)
                VStack(spacing: 4) {
                    HStack(alignment: .firstTextBaseline, spacing: 4) {
                        Text(sec.shortLabel)
                            .font(.system(size: 12, weight: .medium))
                            .foregroundStyle(Color.primary.opacity(0.86))
                            .lineLimit(1)
                        if !sec.sub.isEmpty {
                            Text(sec.sub)
                                .font(.system(size: 11, weight: .regular))
                                .monospacedDigit()
                                .foregroundStyle(DesignTokens.tertiaryText(scheme))
                                .lineLimit(1)
                                .truncationMode(.tail)
                        }
                        Spacer(minLength: 4)
                        Text(sec.value)
                            .font(.system(size: 12, weight: .semibold))
                            .monospacedDigit()
                            .foregroundStyle(sec.isLow ? secTint : Color.primary)
                            .lineLimit(1)
                            .layoutPriority(1)
                    }
                    QuotaProgressBar(pct: sec.pct, tint: secTint, height: 4)
                }
            } else {
                // 单窗口账户：展示主窗口的细进度条以保持视觉平衡
                VStack(spacing: 4) {
                    HStack {
                        Text(primaryItem?.fullLabel ?? section.title)
                            .font(.system(size: 11, weight: .regular))
                            .foregroundStyle(DesignTokens.secondaryText(scheme))
                            .lineLimit(1)
                        Spacer(minLength: 4)
                        Text(primaryItem?.sub.isEmpty == false ? primaryItem!.sub : section.compactStatus)
                            .font(.system(size: 11, weight: .regular))
                            .monospacedDigit()
                            .foregroundStyle(DesignTokens.tertiaryText(scheme))
                            .lineLimit(1)
                    }
                    QuotaProgressBar(pct: primaryItem?.pct, tint: primaryTint, height: 4)
                }
            }
        }
        .padding(.horizontal, 13)
        .padding(.vertical, 12)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(
            RoundedRectangle(cornerRadius: DesignTokens.innerCardRadius, style: .continuous)
                .fill(DesignTokens.cardFill(scheme))
        )
        .overlay(
            RoundedRectangle(cornerRadius: DesignTokens.innerCardRadius, style: .continuous)
                .strokeBorder(DesignTokens.cardBorder(scheme), lineWidth: 0.5)
        )
        .onHover { isHovered = $0 }
    }

    private func primaryMetaText(_ item: QuotaItem?) -> String {
        guard let item else { return "暂无数据" }
        if !item.sub.isEmpty {
            return "\(item.shortLabel) · \(item.sub)"
        }
        return item.shortLabel
    }
}

// MARK: - Large Widget Layout (364 × 382)

struct LargeWidgetContent: View {
    @ObservedObject var model: WidgetModel
    @Environment(\.colorScheme) private var scheme

    private var headerSubtitle: String {
        model.isQuietHours ? "夜间暂停自动刷新" : "每小时自动同步"
    }

    var body: some View {
        VStack(alignment: .leading, spacing: DesignTokens.cardSpacing) {
            // 小组件顶部标题栏（左右额外留白与内卡片内容左缘光学对齐）
            HStack(spacing: 6) {
                Image(systemName: "gauge.with.dots.needle.33percent")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(DesignTokens.secondaryText(scheme))
                Text("Agent 额度")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(Color.primary.opacity(0.78))
                Spacer()
                Text(headerSubtitle)
                    .font(.system(size: 11, weight: .regular))
                    .foregroundStyle(DesignTokens.tertiaryText(scheme))
                    .lineLimit(1)
                RefreshActionButton(isRefreshing: model.isRefreshing) {
                    model.runFetcher(force: true)
                }
            }
            .frame(height: 20)
            .padding(.horizontal, 6)
            .padding(.top, 2)

            // 两个服务卡片垂直平分，同心圆角 12px（22 - 10 = 12）
            ForEach(model.sections) { section in
                LargeProviderCard(section: section)
            }
        }
    }
}

private struct LargeProviderCard: View {
    let section: QuotaSection
    @Environment(\.colorScheme) private var scheme

    private var primary: QuotaItem? { section.items.first }
    private var secondaryItems: [QuotaItem] {
        guard section.items.count > 1 else { return [] }
        return Array(section.items.dropFirst().prefix(2))
    }

    var body: some View {
        let primaryItem = primary
        let primaryTint = primaryItem?.tintColor(for: scheme) ?? section.provider.accentColor(for: scheme)

        VStack(alignment: .leading, spacing: 0) {
            // 卡片顶部：图标 + 标题 + 完整状态
            HStack(spacing: 6) {
                Image(systemName: section.provider.symbol)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(section.provider.accentColor(for: scheme))
                Text(section.title)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(Color.primary)
                    .lineLimit(1)
                Spacer(minLength: 8)
                HStack(spacing: 5) {
                    Circle()
                        .fill(section.statusKind.dotColor(for: scheme))
                        .frame(width: 6, height: 6)
                    Text(section.status)
                        .font(.system(size: 11, weight: .regular))
                        .monospacedDigit()
                        .foregroundStyle(
                            section.statusKind == .warning
                                ? section.statusKind.dotColor(for: scheme)
                                : DesignTokens.secondaryText(scheme)
                        )
                        .lineLimit(1)
                        .truncationMode(.tail)
                }
            }
            .frame(height: 18)

            Spacer(minLength: 8)

            // 核心大数值 (34px Medium, -0.02em) + 说明 + 标准圆环
            HStack(alignment: .center, spacing: 12) {
                HStack(alignment: .center, spacing: 10) {
                    Text(primaryItem?.value ?? "—")
                        .font(.system(size: 34, weight: .medium))
                        .tracking(-0.68)
                        .monospacedDigit()
                        .foregroundStyle(primaryItem?.isLow == true ? primaryTint : Color.primary)
                        .lineLimit(1)
                        .minimumScaleFactor(0.75)

                    VStack(alignment: .leading, spacing: 2) {
                        Text(primaryItem?.fullLabel ?? section.title)
                            .font(.system(size: 13, weight: .medium))
                            .foregroundStyle(Color.primary)
                            .lineLimit(1)
                        Text(largeResetCaption(primaryItem))
                            .font(.system(size: 11, weight: .regular))
                            .monospacedDigit()
                            .foregroundStyle(DesignTokens.secondaryText(scheme))
                            .lineLimit(1)
                            .truncationMode(.tail)
                    }
                }

                Spacer(minLength: 8)

                QuotaRingGauge(
                    pct: primaryItem?.pct,
                    tint: primaryTint,
                    size: 46,
                    lineWidth: 5,
                    symbol: section.provider.symbol,
                    symbolSize: 14
                )
            }

            Spacer(minLength: 10)

            Rectangle()
                .fill(DesignTokens.dividerColor(scheme))
                .frame(height: 0.5)

            Spacer(minLength: 10)

            // 次级窗口列表（经典左标题 + 右对齐等宽数值 + 胶囊条）
            if !secondaryItems.isEmpty {
                VStack(spacing: 8) {
                    ForEach(secondaryItems) { item in
                        let itemTint = item.tintColor(for: scheme)
                        VStack(spacing: 5) {
                            HStack(alignment: .firstTextBaseline, spacing: 6) {
                                Text(item.fullLabel)
                                    .font(.system(size: 13, weight: .medium))
                                    .foregroundStyle(Color.primary)
                                    .lineLimit(1)
                                if !item.sub.isEmpty {
                                    Text(item.sub)
                                        .font(.system(size: 11, weight: .regular))
                                        .monospacedDigit()
                                        .foregroundStyle(DesignTokens.secondaryText(scheme))
                                        .lineLimit(1)
                                        .truncationMode(.tail)
                                }
                                Spacer(minLength: 6)
                                Text(item.value)
                                    .font(.system(size: 14, weight: .semibold))
                                    .monospacedDigit()
                                    .foregroundStyle(item.isLow ? itemTint : Color.primary)
                                    .lineLimit(1)
                                    .layoutPriority(1)
                            }
                            QuotaProgressBar(pct: item.pct, tint: itemTint, height: 4)
                        }
                    }
                }
            } else {
                // 单窗口优雅回退
                VStack(spacing: 5) {
                    HStack(alignment: .firstTextBaseline) {
                        Text("当前窗口余量")
                            .font(.system(size: 13, weight: .medium))
                            .foregroundStyle(Color.primary.opacity(0.85))
                        Spacer()
                        Text(primaryItem?.value ?? "—")
                            .font(.system(size: 14, weight: .semibold))
                            .monospacedDigit()
                            .foregroundStyle(primaryItem?.isLow == true ? primaryTint : Color.primary)
                    }
                    QuotaProgressBar(pct: primaryItem?.pct, tint: primaryTint, height: 4)
                }
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 12)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(
            RoundedRectangle(cornerRadius: DesignTokens.innerCardRadius, style: .continuous)
                .fill(DesignTokens.cardFill(scheme))
        )
        .overlay(
            RoundedRectangle(cornerRadius: DesignTokens.innerCardRadius, style: .continuous)
                .strokeBorder(DesignTokens.cardBorder(scheme), lineWidth: 0.5)
        )
    }

    private func largeResetCaption(_ item: QuotaItem?) -> String {
        guard let item else { return "暂无数据" }
        if item.disabled { return "暂不可用" }
        if item.sub == "待刷新" { return "即将重置" }
        if !item.sub.isEmpty { return "\(item.sub)重置" }
        return "剩余额度"
    }
}

// MARK: - Root Widget Container

struct WidgetView: View {
    @ObservedObject var model: WidgetModel
    @Environment(\.colorScheme) private var scheme

    private var widgetDimensions: CGSize {
        model.widgetSize.dimensions
    }

    var body: some View {
        ZStack {
            // 原生 macOS 15 背后动态毛玻璃材质 (Light: .popover / Dark: .hudWindow)
            VisualEffectBackground(
                material: scheme == .dark ? .hudWindow : .popover,
                cornerRadius: DesignTokens.outerCornerRadius
            )

            // 玻璃底色微调，还原官方 Sequoia 浅色/深色通透磨砂感
            RoundedRectangle(cornerRadius: DesignTokens.outerCornerRadius, style: .continuous)
                .fill(DesignTokens.glassTint(scheme))

            // 小号采用 16px 直接安全边距；中号/大号采用 10px 严格同心边距（22 - 10 = 12）消除外圈相框感
            Group {
                switch model.widgetSize {
                case .small:
                    SmallWidgetContent(model: model)
                        .padding(DesignTokens.outerPadding)
                case .medium:
                    MediumWidgetContent(model: model)
                        .padding(DesignTokens.cardOuterInset)
                case .large:
                    LargeWidgetContent(model: model)
                        .padding(DesignTokens.cardOuterInset)
                }
            }
        }
        .frame(width: widgetDimensions.width, height: widgetDimensions.height)
        .clipShape(RoundedRectangle(cornerRadius: DesignTokens.outerCornerRadius, style: .continuous))
        // 浅色模式极细外轮廓置于高光下方，避免纯白壁纸下边界融化；深色模式不叠黑边
        .overlay(
            RoundedRectangle(cornerRadius: DesignTokens.outerCornerRadius, style: .continuous)
                .strokeBorder(
                    Color.black.opacity(scheme == .light ? 0.05 : 0),
                    lineWidth: 0.5
                )
        )
        // 1px 内描边玻璃高光（浅色 ~0.45，深色 ~0.14）
        .overlay(
            RoundedRectangle(cornerRadius: DesignTokens.outerCornerRadius, style: .continuous)
                .strokeBorder(
                    LinearGradient(
                        colors: scheme == .dark
                            ? [Color.white.opacity(0.22), Color.white.opacity(0.14), Color.white.opacity(0.09)]
                            : [Color.white.opacity(0.62), Color.white.opacity(0.45), Color.white.opacity(0.32)],
                        startPoint: .top,
                        endPoint: .bottom
                    ),
                    lineWidth: 1
                )
        )
        .contextMenu {
            Button("立即刷新") {
                model.runFetcher(force: true)
            }
            Divider()
            Menu("小组件尺寸") {
                ForEach(WidgetSize.allCases) { size in
                    Button {
                        model.widgetSize = size
                    } label: {
                        if model.widgetSize == size {
                            Label(size.menuTitle, systemImage: "checkmark")
                        } else {
                            Text(size.menuTitle)
                        }
                    }
                }
            }
            Menu("外观模式") {
                ForEach(AppearanceMode.allCases) { mode in
                    Button {
                        model.appearanceMode = mode
                    } label: {
                        if model.appearanceMode == mode {
                            Label(mode.menuTitle, systemImage: "checkmark")
                        } else {
                            Text(mode.menuTitle)
                        }
                    }
                }
            }
            Divider()
            Button("退出小组件") {
                NSApp.terminate(nil)
            }
        }
    }
}

// MARK: - AppKit Desktop Host

final class AppDelegate: NSObject, NSApplicationDelegate {
    var window: NSWindow!
    var host: NSHostingView<WidgetView>!
    var cancellables = Set<AnyCancellable>()
    let model = WidgetModel()

    private let desktopLevel = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.desktopIconWindow)) + 1)
    private var statusItem: NSStatusItem?
    private var sizeMenuItems: [WidgetSize: NSMenuItem] = [:]
    private var appearanceMenuItems: [AppearanceMode: NSMenuItem] = [:]
    private var revealTimer: Timer?
    private var powerObservers: [NSObjectProtocol] = []

    private func addStatusMenu() {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        item.autosaveName = "MacAgentQuota"
        if let button = item.button {
            let image = NSImage(systemSymbolName: "gauge.medium", accessibilityDescription: "MacAgentQuota")
            image?.isTemplate = true
            button.image = image
            if image == nil { button.title = "MQ" }
            button.toolTip = "MacAgentQuota"
            button.setAccessibilityLabel("MacAgentQuota")
        }

        let menu = NSMenu()
        menu.autoenablesItems = false
        for (title, action) in [
            ("显示小组件", #selector(showWidget)),
            ("隐藏小组件", #selector(hideWidget)),
            ("立即刷新", #selector(refreshWidget)),
        ] {
            let command = menu.addItem(withTitle: title, action: action, keyEquivalent: "")
            command.target = self
        }

        menu.addItem(.separator())

        // 尺寸切换子菜单
        let sizeRoot = menu.addItem(withTitle: "小组件尺寸", action: nil, keyEquivalent: "")
        let sizeSubmenu = NSMenu()
        for size in WidgetSize.allCases {
            let entry = sizeSubmenu.addItem(withTitle: size.menuTitle, action: #selector(selectSize(_:)), keyEquivalent: "")
            entry.target = self
            entry.representedObject = size.rawValue
            sizeMenuItems[size] = entry
        }
        sizeRoot.submenu = sizeSubmenu

        // 外观切换子菜单
        let appearanceRoot = menu.addItem(withTitle: "外观模式", action: nil, keyEquivalent: "")
        let appearanceSubmenu = NSMenu()
        for mode in AppearanceMode.allCases {
            let entry = appearanceSubmenu.addItem(withTitle: mode.menuTitle, action: #selector(selectAppearance(_:)), keyEquivalent: "")
            entry.target = self
            entry.representedObject = mode.rawValue
            appearanceMenuItems[mode] = entry
        }
        appearanceRoot.submenu = appearanceSubmenu

        menu.addItem(.separator())
        let quit = menu.addItem(withTitle: "退出小组件", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "")
        quit.target = NSApp
        item.menu = menu
        statusItem = item
        syncMenuCheckmarks()
    }

    private func syncMenuCheckmarks() {
        for (size, item) in sizeMenuItems {
            item.state = (size == model.widgetSize) ? .on : .off
        }
        for (mode, item) in appearanceMenuItems {
            item.state = (mode == model.appearanceMode) ? .on : .off
        }
    }

    @objc private func selectSize(_ sender: NSMenuItem) {
        guard let raw = sender.representedObject as? String,
              let size = WidgetSize(rawValue: raw) else { return }
        model.widgetSize = size
    }

    @objc private func selectAppearance(_ sender: NSMenuItem) {
        guard let raw = sender.representedObject as? String,
              let mode = AppearanceMode(rawValue: raw) else { return }
        model.appearanceMode = mode
    }

    @objc private func showWidget() {
        revealTimer?.invalidate()
        // 短暂浮在普通窗口上方，方便找到窗口。
        window.level = .floating
        window.orderFrontRegardless()
        revealTimer = Timer.scheduledTimer(withTimeInterval: 3, repeats: false) { [weak self] _ in
            guard let self else { return }
            self.window.level = self.desktopLevel
        }
    }

    @objc private func hideWidget() {
        revealTimer?.invalidate()
        window.level = desktopLevel
        window.orderOut(nil)
    }

    @objc private func refreshWidget() {
        model.runFetcher(force: true)
    }

    private func applyAppearance() {
        window.appearance = model.appearanceMode.nsAppearance
        window.invalidateShadow()
        syncMenuCheckmarks()
    }

    // 尺寸切换或初始化时，精准对齐官方小组件宽高并锚定右上角且不越界。
    func fitWindow() {
        let targetSize = model.widgetSize.dimensions
        host.frame = NSRect(origin: .zero, size: targetSize)
        var frame = window.frame
        let sizeChanged = abs(frame.width - targetSize.width) > 0.5 || abs(frame.height - targetSize.height) > 0.5
        if sizeChanged {
            frame.origin.x = frame.maxX - targetSize.width
            frame.origin.y = frame.maxY - targetSize.height
            frame.size = targetSize

            if let visible = (window.screen ?? NSScreen.main)?.visibleFrame {
                let margin: CGFloat = 12
                frame.origin.x = min(max(frame.origin.x, visible.minX + margin), visible.maxX - frame.width - margin)
                frame.origin.y = min(max(frame.origin.y, visible.minY + margin), visible.maxY - frame.height - margin)
            }
            window.setFrame(frame, display: true, animate: false)
        }
        window.invalidateShadow()
        syncMenuCheckmarks()
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        let power = NSWorkspace.shared.notificationCenter
        powerObservers = [
            power.addObserver(forName: NSWorkspace.willSleepNotification, object: nil, queue: .main) { [weak self] _ in
                self?.model.pauseForSleep()
            },
            power.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { [weak self] _ in
                self?.model.resumeFromSleep()
            },
        ]

        let initialSize = model.widgetSize.dimensions
        host = NSHostingView(rootView: WidgetView(model: model))
        host.frame = NSRect(origin: .zero, size: initialSize)
        host.wantsLayer = true
        host.layer?.backgroundColor = NSColor.clear.cgColor

        window = NSWindow(
            contentRect: NSRect(origin: .zero, size: initialSize),
            styleMask: [.borderless],
            backing: .buffered,
            defer: false
        )
        window.contentView = host
        window.isOpaque = false
        window.backgroundColor = .clear
        window.hasShadow = true
        window.appearance = model.appearanceMode.nsAppearance
        // 贴在桌面层：比桌面图标高一层（不然会被访达的桌面图标盖住，点不到也拖不动），但仍在所有普通窗口之下
        window.level = desktopLevel
        window.collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle]
        window.isMovableByWindowBackground = true

        if !window.setFrameUsingName("MacAgentQuota"), let visible = NSScreen.main?.visibleFrame {
            window.setFrameOrigin(
                NSPoint(x: visible.maxX - initialSize.width - 24, y: visible.maxY - initialSize.height - 24)
            )
        }
        window.setFrameAutosaveName("MacAgentQuota")
        fitWindow()
        window.orderFront(nil)
        addStatusMenu()

        model.$widgetSize
            .dropFirst()
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in
                DispatchQueue.main.async { self?.fitWindow() }
            }
            .store(in: &cancellables)

        model.$appearanceMode
            .dropFirst()
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in
                DispatchQueue.main.async { self?.applyAppearance() }
            }
            .store(in: &cancellables)
    }

    func applicationWillTerminate(_ notification: Notification) {
        let power = NSWorkspace.shared.notificationCenter
        powerObservers.forEach { power.removeObserver($0) }
        model.pauseForSleep()
    }
}

let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.setActivationPolicy(.accessory)
app.run()
