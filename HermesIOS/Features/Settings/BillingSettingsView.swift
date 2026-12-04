import SwiftUI

/// The usage screen — the desktop's "Billing" page.
///
/// The plan the account is on is the model catalog's own report: the gateway
/// stamps the plan's allowance on the provider the subscription belongs to.
/// The token and cost figures are what this session has used so far.
struct BillingSettingsView: View {
    @Environment(HermesStore.self) private var store
    @Environment(AppSettings.self) private var settings

    @State private var billing = BillingSettingsStore()

    var body: some View {
        List {
            planSection
            gaugesSection
            usageSection
            if let errorMessage = billing.errorMessage {
                Section {
                    InlineBanner(kind: .error, title: "無法讀取方案資訊", message: errorMessage)
                        .listRowInsets(EdgeInsets())
                        .listRowBackground(Color.clear)
                }
            }
        }
        .listStyle(.insetGrouped)
        .navigationTitle("用量")
        .task {
            await billing.configure(with: settings)
            await billing.load()
        }
        .refreshable { await billing.load() }
    }

    // MARK: - Plan

    private var planSection: some View {
        Section {
            if let plan = billing.plannedProviders.first?.planUsage {
                SettingsDetailRow(key: "方案", value: plan.plan ?? "未知")
                if let kind = plan.kind {
                    SettingsDetailRow(key: "額度類型", value: kind)
                }
                if let paused = plan.pausedReason, !paused.isEmpty {
                    InlineBanner(kind: .warning, title: "額度已暫停", message: paused)
                        .listRowInsets(EdgeInsets())
                        .listRowBackground(Color.clear)
                }
            } else if billing.isLoading {
                ProgressView().controlSize(.small)
            } else {
                Text("這個帳號沒有回報用量方案；它可能使用自己的 API 金鑰而不是訂閱方案。")
                    .font(Typo.meta)
                    .foregroundStyle(Palette.textTertiary)
            }
        } header: {
            SettingsSectionLabel(title: "方案")
        }
    }

    // MARK: - Gauges

    private var gaugesSection: some View {
        Section {
            let gauges = billing.plannedProviders.first?.planUsage?.gauges ?? []
            if gauges.isEmpty {
                Text("沒有額度計數器。")
                    .font(Typo.meta)
                    .foregroundStyle(Palette.textTertiary)
            } else {
                ForEach(Array(gauges.enumerated()), id: \.offset) { _, gauge in
                    gaugeRow(gauge)
                }
            }
        } header: {
            SettingsSectionLabel(title: "額度")
        } footer: {
            Text("計數器由模型目錄回報，代表這個方案還剩多少可用量。")
        }
    }

    private func gaugeRow(_ gauge: SettingsModelProvider.PlanUsage.Gauge) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(gauge.label ?? gauge.title ?? "額度")
                    .font(Typo.body)
                    .foregroundStyle(Palette.textPrimary)
                Spacer(minLength: 8)
                Text(SettingsFormat.percent(gauge.leftFraction ?? 0))
                    .font(Typo.meta)
                    .foregroundStyle(Palette.textSecondary)
            }
            ProgressView(value: max(0, min(1, gauge.leftFraction ?? 0)))
                .tint(gaugeTint(gauge.style))
            if let scope = gauge.scope, !scope.isEmpty {
                Text(scope)
                    .font(Typo.micro)
                    .foregroundStyle(Palette.textTertiary)
            }
        }
        .padding(.vertical, 2)
    }

    private func gaugeTint(_ style: String?) -> Color {
        switch style {
        case "red": return Palette.badgeRed
        case "yellow": return Palette.badgeAmber
        default: return Palette.badgeGreen
        }
    }

    // MARK: - Usage

    private var usageSection: some View {
        Section {
            SettingsDetailRow(key: "輸入權杖", value: SettingsFormat.tokens(store.usage.inputTokens))
            SettingsDetailRow(key: "輸出權杖", value: SettingsFormat.tokens(store.usage.outputTokens))
            SettingsDetailRow(key: "合計權杖", value: SettingsFormat.tokens(store.usage.totalTokens))
            SettingsDetailRow(key: "花費", value: SettingsFormat.cost(store.usage.costUSD))
        } header: {
            SettingsSectionLabel(title: "本次對話用量")
        } footer: {
            Text("這是這個對話目前累計的用量；整個帳號的帳單與方案餘額請在 Hermes 網頁版查看。")
        }
    }
}
