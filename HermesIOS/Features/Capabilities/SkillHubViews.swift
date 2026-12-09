import SwiftUI

// MARK: - Hub search results

/// One row of a hub search.
///
/// The hub's own row, kept apart from the catalogue's: it installs by
/// identifier, so it carries its own actions instead of the catalogue's
/// install button.
struct SkillHubResultRow: View {

    var result: SkillHubResult
    var store: CatalogStore
    var onOpenDetail: () -> Void

    private var isInstalled: Bool { store.isHubInstalled(result) }
    private var isBusy: Bool { store.busyHubIdentifiers.contains(result.identifier) }

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 6) {
                    Text(result.name.isEmpty ? result.identifier : result.name)
                        .font(Typo.body).fontWeight(.medium)
                        .foregroundStyle(Palette.textPrimary)
                        .lineLimit(1)

                    TagPill(
                        text: SkillHubLogic.trustLabel(result.trustLevel),
                        tint: SkillHubTrust.tint(for: result.trustLevel)
                    )
                    TagPill(text: result.source, tint: Palette.textSecondary)

                    if isInstalled {
                        TagPill(text: "已安裝", systemImage: "checkmark.circle.fill", tint: Palette.badgeGreen)
                    }
                }

                if !result.description.isEmpty {
                    Text(result.description)
                        .font(Typo.meta)
                        .foregroundStyle(Palette.textTertiary)
                        .lineLimit(2)
                        .fixedSize(horizontal: false, vertical: true)
                }

                if !result.tags.isEmpty {
                    HStack(spacing: 6) {
                        ForEach(result.tags.prefix(5), id: \.self) { tag in
                            TagPill(text: tag, tint: Palette.textSecondary)
                        }
                    }
                }

                Text(result.identifier)
                    .font(Typo.monoSmall)
                    .foregroundStyle(Palette.textTertiary)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }

            Spacer(minLength: 6)

            VStack(spacing: 6) {
                SecondaryButton(title: "詳細", systemImage: "doc.text.magnifyingglass") {
                    onOpenDetail()
                }
                if isInstalled {
                    TagPill(text: "已安裝", systemImage: "checkmark.circle.fill", tint: Palette.badgeGreen)
                } else {
                    SecondaryButton(title: "安裝", systemImage: "arrow.down.circle") {
                        Task { await store.installHubSkill(identifier: result.identifier) }
                    }
                }
            }
            .frame(width: 96)
        }
        .padding(.vertical, 6)
        .contentShape(Rectangle())
    }
}


// MARK: - Official skills

/// One optional skill that ships with Hermes but installs on demand.
///
/// The gateway marks these installed per profile itself, so the row reads
/// that flag rather than guessing from the lock file.
struct SkillHubOfficialRow: View {

    var skill: OfficialSkillInfo
    var store: CatalogStore
    var onOpenDetail: () -> Void

    private var isBusy: Bool { store.busyHubIdentifiers.contains(skill.identifier) }

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 6) {
                    Text(skill.name.isEmpty ? skill.identifier : skill.name)
                        .font(Typo.body).fontWeight(.medium)
                        .foregroundStyle(Palette.textPrimary)
                        .lineLimit(1)

                    TagPill(text: "官方", tint: Primitive.blue)

                    if skill.installed {
                        TagPill(text: "已安裝", systemImage: "checkmark.circle.fill", tint: Palette.badgeGreen)
                    }
                }

                if !skill.description.isEmpty {
                    Text(skill.description)
                        .font(Typo.meta)
                        .foregroundStyle(Palette.textTertiary)
                        .lineLimit(2)
                        .fixedSize(horizontal: false, vertical: true)
                }

                Text(skill.identifier)
                    .font(Typo.monoSmall)
                    .foregroundStyle(Palette.textTertiary)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }

            Spacer(minLength: 6)

            VStack(spacing: 6) {
                SecondaryButton(title: "詳細", systemImage: "doc.text.magnifyingglass") {
                    onOpenDetail()
                }
                if skill.installed {
                    TagPill(text: "已安裝", systemImage: "checkmark.circle.fill", tint: Palette.badgeGreen)
                } else {
                    SecondaryButton(title: "安裝", systemImage: "arrow.down.circle") {
                        Task { await store.installHubSkill(identifier: skill.identifier) }
                    }
                }
            }
            .frame(width: 96)
        }
        .padding(.vertical, 6)
        .contentShape(Rectangle())
    }
}

// MARK: - Connected sources

/// The sources the gateway is connected to.
///
/// A source that is down or rate-limited says so, rather than pretending the
/// search covered it.
struct SkillHubSourcesRow: View {

    var sources: [SkillHubSource]

    var body: some View {
        VStack(alignment: .leading, spacing: Metrics.space2) {
            HStack(spacing: 6) {
                Image(systemName: "globe")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(Palette.textTertiary)
                Text("已連接的來源")
                    .font(Typo.caption)
                    .foregroundStyle(Palette.textTertiary)
                    .textCase(.uppercase)
                    .tracking(0.6)
            }

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    ForEach(sources) { source in
                        sourceTag(source)
                    }
                }
                .padding(.vertical, 1)
            }

            ForEach(problems) { problem in
                Label(problem.reason, systemImage: "exclamationmark.triangle.fill")
                    .font(Typo.meta)
                    .foregroundStyle(Palette.badgeAmber)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    /// The sources that need a warning, each with its reason.
    private var problems: [SourceProblem] {
        sources.compactMap { source in
            guard let reason = SkillHubLogic.attentionReason(
                sourceID: source.id,
                available: source.available,
                rateLimited: source.rateLimited
            ) else { return nil }
            return SourceProblem(id: source.id, reason: reason)
        }
    }

    /// One source that is down or rate-limited.
    private struct SourceProblem: Identifiable {
        var id: String
        var reason: String
    }

    private func sourceTag(_ source: SkillHubSource) -> some View {
        let label = SkillHubLogic.sourceLabel(sourceID: source.id, fallback: source.label)
        let needsAttention = source.available == false || source.rateLimited == true
        let text = source.rateLimited == true ? "\(label)（速率受限）" : label

        return TagPill(
            text: text,
            systemImage: needsAttention ? "exclamationmark.triangle.fill" : nil,
            tint: needsAttention ? Palette.badgeAmber : Palette.textSecondary
        )
    }
}

// MARK: - Search meta

/// What a search found: how many, how long, and where they came from.
struct SkillHubSearchMeta: View {

    var count: Int
    var milliseconds: Int?
    var sourceCounts: [String: Int]
    var timedOut: [String]

    var body: some View {
        VStack(alignment: .leading, spacing: Metrics.space2) {
            HStack(spacing: 6) {
                TagPill(text: "\(count) 筆結果", tint: Palette.textSecondary)
                if let milliseconds {
                    Text(String(format: "%.1f 秒", Double(milliseconds) / 1000))
                        .font(Typo.monoSmall)
                        .foregroundStyle(Palette.textTertiary)
                }
            }

            if !sourceCounts.isEmpty {
                HStack(spacing: 6) {
                    ForEach(sourceCounts.sorted { $0.key < $1.key }, id: \.key) { entry in
                        Text("\(SkillHubLogic.sourceLabel(sourceID: entry.key, fallback: entry.key)):\(entry.value)")
                            .font(Typo.monoSmall)
                            .foregroundStyle(Palette.textTertiary)
                    }
                }
            }

            if !timedOut.isEmpty {
                Label(
                    "\(timedOut.map { SkillHubLogic.sourceLabel(sourceID: $0, fallback: $0) }.joined(separator: "、")) 逾時",
                    systemImage: "exclamationmark.triangle.fill"
                )
                .font(Typo.meta)
                .foregroundStyle(Palette.badgeAmber)
                .fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}

// MARK: - Preview panel

/// A skill's SKILL.md and its file manifest, read without installing it.
struct SkillHubPreviewPanel: View {

    var preview: SkillHubPreview

    var body: some View {
        VStack(alignment: .leading, spacing: Metrics.space3) {
            if !preview.tags.isEmpty {
                VStack(alignment: .leading, spacing: Metrics.space2) {
                    SectionHeader("標籤")
                    CatalogFlowTags(tags: preview.tags)
                }
            }

            if !preview.files.isEmpty {
                VStack(alignment: .leading, spacing: Metrics.space2) {
                    SectionHeader("檔案")
                    SurfaceCard {
                        VStack(alignment: .leading, spacing: 3) {
                            ForEach(preview.files, id: \.self) { file in
                                Text(file)
                                    .font(Typo.monoSmall)
                                    .foregroundStyle(Palette.textSecondary)
                            }
                        }
                    }
                }
            }

            VStack(alignment: .leading, spacing: Metrics.space2) {
                SectionHeader("SKILL.md")
                SurfaceCard {
                    Text(preview.skillMd.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                         ? "這個技能沒有 SKILL.md 內容。"
                         : preview.skillMd)
                        .font(Typo.monoSmall)
                        .foregroundStyle(Palette.textSecondary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .textSelection(.enabled)
                }
            }
        }
    }
}

// MARK: - Scan panel

/// The scanner's verdict on one skill.
struct SkillHubScanPanel: View {

    var scan: SkillHubScanResult

    private var verdict: SkillHubVerdict { SkillHubLogic.verdict(scan.verdict) }
    private var policy: SkillHubPolicy { SkillHubLogic.policy(scan.policy) }

    var body: some View {
        VStack(alignment: .leading, spacing: Metrics.space3) {
            verdictHeader

            if !scan.summary.isEmpty {
                Text(scan.summary)
                    .font(Typo.callout)
                    .foregroundStyle(Palette.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            severityTally

            if let reason = scan.policyReason, !reason.isEmpty {
                Text(reason)
                    .font(Typo.meta)
                    .foregroundStyle(Palette.textTertiary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            if !scan.findings.isEmpty {
                findingsList
            }
        }
    }

    private var verdictHeader: some View {
        HStack(alignment: .top, spacing: Metrics.space3) {
            Image(systemName: SkillHubTrust.verdictSymbol(verdict))
                .font(.system(size: 26, weight: .medium))
                .foregroundStyle(SkillHubTrust.tint(for: verdict))

            VStack(alignment: .leading, spacing: 3) {
                Text("判定：\(SkillHubTrust.verdictLabel(verdict))")
                    .font(Typo.section)
                    .foregroundStyle(Palette.textPrimary)
                Text("\(scan.trustLevel) 來源 · \(scan.findings.count) 項發現")
                    .font(Typo.meta)
                    .foregroundStyle(Palette.textTertiary)
            }

            Spacer(minLength: 0)

            TagPill(
                text: SkillHubTrust.policyLabel(policy),
                systemImage: SkillHubTrust.policySymbol(policy),
                tint: SkillHubTrust.tint(for: policy)
            )
        }
        .padding(Metrics.space3)
        .background {
            RoundedRectangle(cornerRadius: Metrics.radiusControl, style: .continuous)
                .fill(SkillHubTrust.tint(for: verdict).opacity(0.10))
        }
        .overlay {
            RoundedRectangle(cornerRadius: Metrics.radiusControl, style: .continuous)
                .strokeBorder(SkillHubTrust.tint(for: verdict).opacity(0.25), lineWidth: Metrics.hairline)
        }
    }

    private var severityTally: some View {
        HStack(spacing: 6) {
            ForEach(["critical", "high", "medium", "low"], id: \.self) { severity in
                let count = scan.severityCounts[severity] ?? 0
                if count > 0 {
                    TagPill(
                        text: "\(count) \(SkillHubTrust.severityLabel(severity))",
                        tint: SkillHubTrust.severityTint(severity)
                    )
                }
            }
            if scan.findings.isEmpty {
                Label("沒有發現可疑模式", systemImage: "checkmark.circle.fill")
                    .font(Typo.meta)
                    .foregroundStyle(Palette.badgeGreen)
            }
        }
    }

    private var findingsList: some View {
        VStack(alignment: .leading, spacing: Metrics.space2) {
            SectionHeader("發現")
            SurfaceCard(padding: Metrics.space2) {
                VStack(alignment: .leading, spacing: Metrics.space3) {
                    ForEach(Array(scan.findings.enumerated()), id: \.offset) { _, finding in
                        VStack(alignment: .leading, spacing: 4) {
                            HStack(spacing: 6) {
                                TagPill(
                                    text: SkillHubTrust.severityLabel(finding.severity),
                                    tint: SkillHubTrust.severityTint(finding.severity)
                                )
                                Text(finding.category)
                                    .font(Typo.ui).fontWeight(.medium)
                                    .foregroundStyle(Palette.textPrimary)
                            }

                            if !finding.file.isEmpty {
                                Text(finding.line.map { "\(finding.file):\($0)" } ?? finding.file)
                                    .font(Typo.monoSmall)
                                    .foregroundStyle(Palette.textTertiary)
                            }

                            if !finding.description.isEmpty {
                                Text(finding.description)
                                    .font(Typo.meta)
                                    .foregroundStyle(Palette.textSecondary)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                        }
                    }
                }
            }
        }
    }
}


// MARK: - Detail sheet

/// One hub skill in full: its SKILL.md and its security scan.
///
/// The desktop opens this in a dialog with the two actions in the footer; a
/// phone pushes a sheet with the two readings as tabs.
struct SkillHubDetailSheet: View {

    var result: SkillHubResult
    var store: CatalogStore

    @Environment(\.dismiss) private var dismiss
    @State private var tab: Tab = .readme
    @State private var didScan = false

    enum Tab: String, CaseIterable, Identifiable {
        case readme
        case scan

        var id: String { rawValue }

        var title: String {
            switch self {
            case .readme: return "閱讀 SKILL.md"
            case .scan: return "安全掃描"
            }
        }

        var symbol: String {
            switch self {
            case .readme: return "doc.text"
            case .scan: return "shield.lefthalf.filled"
            }
        }
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: Metrics.space4) {
                    header

                    Picker("詳細內容", selection: $tab) {
                        ForEach(Tab.allCases) { tab in
                            Text(tab.title).tag(tab)
                        }
                    }
                    .pickerStyle(.segmented)
                    .onChange(of: tab) { _, next in
                        // The scan is expensive, so it only runs when the
                        // reader asks for it.
                        if next == .scan, !didScan {
                            didScan = true
                            Task { await store.runHubScan(identifier: result.identifier) }
                        }
                    }

                    body(for: tab)
                }
                .padding(Metrics.gutter)
            }
            .background(Palette.canvas.ignoresSafeArea())
            .navigationTitle(result.name.isEmpty ? result.identifier : result.name)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("關閉") { dismiss() }
                }
            }
            .safeAreaInset(edge: .bottom) { actionBar }
        }
        .task {
            await store.loadHubPreview(identifier: result.identifier)
        }
    }

    // MARK: - Sections

    private var header: some View {
        VStack(alignment: .leading, spacing: Metrics.space2) {
            HStack(spacing: 6) {
                TagPill(
                    text: SkillHubLogic.trustLabel(result.trustLevel),
                    tint: SkillHubTrust.tint(for: result.trustLevel)
                )
                TagPill(text: result.source, tint: Palette.textSecondary)
                if store.isHubInstalled(result) {
                    TagPill(text: "已安裝", systemImage: "checkmark.circle.fill", tint: Palette.badgeGreen)
                }
            }

            if !result.description.isEmpty {
                Text(result.description)
                    .font(Typo.callout)
                    .foregroundStyle(Palette.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            Text(result.identifier)
                .font(Typo.monoSmall)
                .foregroundStyle(Palette.textTertiary)
                .textSelection(.enabled)
        }
    }

    @ViewBuilder
    private func body(for tab: Tab) -> some View {
        switch tab {
        case .readme:
            readmeBody
        case .scan:
            scanBody
        }
    }

    @ViewBuilder
    private var readmeBody: some View {
        if store.isLoadingPreview {
            ProgressView("正在讀取 SKILL.md…")
                .font(Typo.callout)
                .foregroundStyle(Palette.textSecondary)
                .frame(maxWidth: .infinity)
                .padding(.vertical, Metrics.space6)
        } else if let error = store.hubPreviewError {
            InlineBanner(kind: .error, title: "讀不到技能內容", message: error)
        } else if let preview = store.hubPreview, store.hubPreviewIdentifier == result.identifier {
            SkillHubPreviewPanel(preview: preview)
        } else {
            Text("讀不到這個技能的內容。")
                .font(Typo.callout)
                .foregroundStyle(Palette.textTertiary)
                .frame(maxWidth: .infinity)
                .padding(.vertical, Metrics.space6)
        }
    }

    @ViewBuilder
    private var scanBody: some View {
        if store.isScanning {
            ProgressView("正在抓取並掃描技能…")
                .font(Typo.callout)
                .foregroundStyle(Palette.textSecondary)
                .frame(maxWidth: .infinity)
                .padding(.vertical, Metrics.space6)
        } else if let error = store.hubScanError {
            InlineBanner(kind: .error, title: "掃描失敗", message: error)
        } else if let scan = store.hubScan, store.hubScanIdentifier == result.identifier {
            SkillHubScanPanel(scan: scan)
        } else {
            VStack(spacing: Metrics.space3) {
                Text("尚未掃描這個技能。")
                    .font(Typo.callout)
                    .foregroundStyle(Palette.textTertiary)
                SecondaryButton(title: "重新掃描", systemImage: "shield.lefthalf.filled") {
                    didScan = true
                    Task { await store.runHubScan(identifier: result.identifier) }
                }
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, Metrics.space6)
        }
    }

    // MARK: - Action

    @ViewBuilder
    private var actionBar: some View {
        VStack(spacing: Metrics.space2) {
            if store.isHubInstalled(result) {
                TagPill(text: "已安裝", systemImage: "checkmark.circle.fill", tint: Palette.badgeGreen)
            } else {
                PrimaryButton(
                    title: "安裝",
                    systemImage: "arrow.down.circle",
                    isLoading: store.busyHubIdentifiers.contains(result.identifier)
                ) {
                    Task { await store.installHubSkill(identifier: result.identifier) }
                }
            }
        }
        .padding(.horizontal, Metrics.gutter)
        .padding(.top, Metrics.space3)
        .padding(.bottom, Metrics.space2)
        .background {
            Rectangle()
                .fill(Palette.stage)
                .ignoresSafeArea(edges: .bottom)
                .overlay(alignment: .top) {
                    Rectangle()
                        .fill(Palette.separator)
                        .frame(height: Metrics.hairline)
                }
        }
    }
}

// MARK: - Colours

/// The hub's colours and wording.
///
/// The desktop maps a trust level, a verdict and a policy to a tone; this
/// is that mapping in the phone's palette.
enum SkillHubTrust {

    static func tint(for level: String) -> Color {
        switch level {
        case "builtin": return Primitive.blue
        case "trusted": return Palette.badgeGreen
        case "community": return Palette.badgeAmber
        default: return Palette.textSecondary
        }
    }

    static func tint(for verdict: SkillHubVerdict) -> Color {
        switch SkillHubLogic.tone(for: verdict) {
        case .positive: return Palette.badgeGreen
        case .caution: return Palette.badgeAmber
        case .negative: return Palette.badgeRed
        case .neutral: return Palette.textSecondary
        }
    }

    static func tint(for policy: SkillHubPolicy) -> Color {
        switch SkillHubLogic.tone(for: policy) {
        case .positive: return Palette.badgeGreen
        case .caution: return Palette.badgeAmber
        case .negative: return Palette.badgeRed
        case .neutral: return Palette.textSecondary
        }
    }

    static func verdictSymbol(_ verdict: SkillHubVerdict) -> String {
        switch verdict {
        case .safe: return "checkmark.shield.fill"
        case .caution: return "exclamationmark.shield.fill"
        case .dangerous: return "xmark.shield.fill"
        case .unknown: return "questionmark.shield.fill"
        }
    }

    static func verdictLabel(_ verdict: SkillHubVerdict) -> String {
        switch verdict {
        case .safe: return "安全"
        case .caution: return "謹慎"
        case .dangerous: return "危險"
        case .unknown: return "未知"
        }
    }

    static func policySymbol(_ policy: SkillHubPolicy) -> String {
        switch policy {
        case .allow: return "checkmark.circle.fill"
        case .ask: return "questionmark.circle.fill"
        case .block: return "xmark.circle.fill"
        case .unknown: return "circle.dashed"
        }
    }

    static func policyLabel(_ policy: SkillHubPolicy) -> String {
        switch policy {
        case .allow: return "允許安裝"
        case .ask: return "需要確認"
        case .block: return "禁止安裝"
        case .unknown: return "未知的政策"
        }
    }

    static func severityLabel(_ severity: String) -> String {
        switch severity.lowercased() {
        case "critical": return "嚴重"
        case "high": return "高"
        case "medium": return "中"
        case "low": return "低"
        default: return severity
        }
    }

    static func severityTint(_ severity: String) -> Color {
        switch severity.lowercased() {
        case "critical", "high": return Palette.badgeRed
        case "medium": return Palette.badgeAmber
        case "low": return Palette.textSecondary
        default: return Palette.textSecondary
        }
    }
}
