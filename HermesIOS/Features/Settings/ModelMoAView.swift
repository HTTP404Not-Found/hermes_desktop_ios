import SwiftUI

/// The Mixture-of-Agents editor — the desktop's model-settings MoA panel.
///
/// A preset is an aggregator plus the reference models it reads. The desktop
/// saves 600 milliseconds after the last edit and only when the configuration
/// is complete: the gateway refuses a half-filled preset with 422, so the save
/// waits for the edit to finish instead of "repairing" the payload
/// (apps/desktop/src/app/settings/model-settings.tsx).
struct ModelMoAView: View {
    @Environment(AppSettings.self) private var settings

    @State private var store = MoaSettingsStore()
    @State private var picking: MoaSettingsStore.SlotTarget?

    var body: some View {
        List {
            presetSection

            if let preset = store.preset {
                aggregatorSection(preset)
                referenceSection(preset)
                policySection(preset)
            }

            statusSection
        }
        .listStyle(.insetGrouped)
        .navigationTitle("混合代理")
        .navigationBarTitleDisplayMode(.inline)
        .task {
            await store.configure(with: settings)
            await store.load()
        }
        .sheet(item: $picking) { target in
            SettingsModelPicker(title: target.title) { provider, model in
                store.fill(target, provider: provider, model: model)
            }
        }
    }

    // MARK: - Sections

    private var presetSection: some View {
        Section {
            if store.presetNames.isEmpty {
                Text(store.isLoading ? "載入中…" : "這個閘道器沒有回報任何混合代理設定。")
                    .font(Typo.meta)
                    .foregroundStyle(Palette.textTertiary)
            } else {
                Picker("設定組", selection: Binding(
                    get: { store.selectedPreset },
                    set: { store.select(preset: $0) }
                )) {
                    ForEach(store.presetNames, id: \.self) { name in
                        Text(name).tag(name)
                    }
                }
                .pickerStyle(.menu)

                Toggle("啟用這組設定", isOn: Binding(
                    get: { store.preset?.enabled ?? true },
                    set: { store.setEnabled($0) }
                ))

                Button {
                    store.setDefaultPreset()
                } label: {
                    HStack {
                        Text("設為預設")
                        Spacer()
                        if store.config?.defaultPreset == store.selectedPreset {
                            Image(systemName: "checkmark")
                                .font(.system(size: 12, weight: .semibold))
                                .foregroundStyle(Palette.textTertiary)
                        }
                    }
                }
                .disabled(store.config?.defaultPreset == store.selectedPreset)
            }
        } header: {
            SettingsSectionLabel(title: "設定組")
        } footer: {
            Text("每組設定有一個彙整模型與幾個參考模型；彙整模型會讀取參考模型的回答再產出最終結果。")
        }
    }

    private func aggregatorSection(_ preset: MoaPreset) -> some View {
        Section {
            Button {
                picking = .aggregator
            } label: {
                HStack {
                    Text("彙整模型")
                    Spacer()
                    Text(slotLabel(preset.aggregator))
                        .font(Typo.meta)
                        .foregroundStyle(Palette.textTertiary)
                        .lineLimit(1)
                    Image(systemName: "chevron.right")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(Palette.textTertiary)
                }
            }
        } header: {
            SettingsSectionLabel(title: "彙整模型")
        } footer: {
            Text("最後產出答案的模型。")
        }
    }

    private func referenceSection(_ preset: MoaPreset) -> some View {
        Section {
            ForEach(Array((preset.referenceModels ?? []).enumerated()), id: \.offset) { index, slot in
                HStack {
                    Button {
                        picking = .reference(index)
                    } label: {
                        HStack {
                            Text(slotLabel(slot))
                                .font(Typo.body)
                                .foregroundStyle(Palette.textPrimary)
                                .lineLimit(1)
                            Spacer()
                            Image(systemName: "chevron.right")
                                .font(.system(size: 11, weight: .semibold))
                                .foregroundStyle(Palette.textTertiary)
                        }
                    }
                    .buttonStyle(.plain)

                    Toggle("", isOn: Binding(
                        get: { slot.enabled ?? true },
                        set: { store.setReferenceEnabled(index: index, enabled: $0) }
                    ))
                    .labelsHidden()

                    Button {
                        store.removeReference(at: index)
                    } label: {
                        Image(systemName: "minus.circle.fill")
                            .font(.system(size: 16))
                            .foregroundStyle(Palette.textTertiary)
                    }
                    .buttonStyle(.plain)
                }
            }

            Button {
                store.addReference()
            } label: {
                Label("新增參考模型", systemImage: "plus.circle.fill")
                    .font(Typo.body)
            }
        } header: {
            SettingsSectionLabel(title: "參考模型")
        } footer: {
            Text("參考模型是彙整模型讀取的材料；關掉其中一個，它就不會再被讀取。")
        }
    }

    private func policySection(_ preset: MoaPreset) -> some View {
        Section {
            Picker("參考模型失效時", selection: Binding(
                get: { preset.degradedReferencePolicy ?? "loud" },
                set: { store.setDegradedPolicy($0) }
            )) {
                Text("大聲提醒").tag("loud")
                Text("安靜略過").tag("silent")
            }
            .pickerStyle(.menu)
        } header: {
            SettingsSectionLabel(title: "參考模型失效時")
        } footer: {
            Text("參考模型讀不到時，是要明確提醒，還是安靜略過它。")
        }
    }

    private var statusSection: some View {
        Section {
            if store.isSaving {
                HStack {
                    Text("儲存中…")
                        .font(Typo.meta)
                        .foregroundStyle(Palette.textTertiary)
                    Spacer()
                    ProgressView().controlSize(.small)
                }
            } else if store.isPendingSave {
                Text("設定還沒填完，填完後會自動儲存。")
                    .font(Typo.meta)
                    .foregroundStyle(Palette.textTertiary)
            }
            if let notice = store.notice {
                Text(notice)
                    .font(Typo.meta)
                    .foregroundStyle(Palette.textSecondary)
            }
            if let error = store.errorMessage {
                Text(error)
                    .font(Typo.meta)
                    .foregroundStyle(Palette.textSecondary)
            }
        }
    }

    private func slotLabel(_ slot: MoaModelSlot?) -> String {
        let provider = slot?.provider ?? ""
        let model = slot?.model ?? ""
        if provider.isEmpty && model.isEmpty { return "尚未選擇" }
        if provider.isEmpty { return model }
        if model.isEmpty { return provider }
        return "\(provider) · \(model)"
    }
}

/// The state behind the Mixture-of-Agents editor.
@MainActor
@Observable
final class MoaSettingsStore {
    /// Which slot the model picker is filling.
    enum SlotTarget: Identifiable, Hashable {
        case aggregator
        case reference(Int)

        var id: String {
            switch self {
            case .aggregator: return "aggregator"
            case .reference(let index): return "reference-\(index)"
            }
        }

        var title: String {
            switch self {
            case .aggregator: return "選擇彙整模型"
            case .reference: return "選擇參考模型"
            }
        }
    }

    private(set) var config: MoaConfig?
    private(set) var selectedPreset = ""
    private(set) var isLoading = false
    private(set) var isSaving = false
    /// The edit is waiting for the rest of the configuration.
    private(set) var isPendingSave = false
    private(set) var errorMessage: String?
    private(set) var notice: String?

    @ObservationIgnored private let client = HermesClient()
    @ObservationIgnored private var saveTask: Task<Void, Never>?
    /// Every edit moves the generation on, so a slow answer from an older
    /// edit cannot repaint over a newer one.
    @ObservationIgnored private var generation = 0

    func configure(with settings: AppSettings) async {
        await client.configure(baseURL: settings.normalizedServerURL, apiKey: settings.apiKey)
    }

    func load() async {
        isLoading = true
        defer { isLoading = false }
        do {
            let loaded = try await client.moaModels()
            config = loaded
            selectedPreset = loaded.defaultPreset
                ?? loaded.presets?.keys.sorted().first
                ?? ""
            errorMessage = nil
        } catch {
            // A gateway without the MoA routes has no presets here; the panel
            // stays empty instead of failing the whole screen.
            config = nil
            errorMessage = HermesStore.describe(error)
        }
    }

    /// The preset being edited.
    var preset: MoaPreset? {
        config?.presets?[selectedPreset]
    }

    var presetNames: [String] {
        (config?.presets ?? [:]).keys.sorted()
    }

    func select(preset name: String) {
        selectedPreset = name
    }

    /// Fill a slot with the provider and model that were picked.
    func fill(_ target: SlotTarget, provider: String, model: String) {
        edit { config in
            guard var presets = config.presets,
                  var preset = presets[self.selectedPreset]
            else { return }
            switch target {
            case .aggregator:
                var slot = preset.aggregator ?? MoaModelSlot()
                slot.provider = provider
                slot.model = model
                preset.aggregator = slot
            case .reference(let index):
                var models = preset.referenceModels ?? []
                guard models.indices.contains(index) else { return }
                models[index].provider = provider
                models[index].model = model
                preset.referenceModels = models
            }
            presets[self.selectedPreset] = preset
            config.presets = presets
        }
    }

    func setEnabled(_ enabled: Bool) {
        edit { config in
            guard var presets = config.presets,
                  var preset = presets[self.selectedPreset]
            else { return }
            preset.enabled = enabled
            presets[self.selectedPreset] = preset
            config.presets = presets
        }
    }

    func setReferenceEnabled(index: Int, enabled: Bool) {
        edit { config in
            guard var presets = config.presets,
                  var preset = presets[self.selectedPreset]
            else { return }
            var models = preset.referenceModels ?? []
            guard models.indices.contains(index) else { return }
            models[index].enabled = enabled
            preset.referenceModels = models
            presets[self.selectedPreset] = preset
            config.presets = presets
        }
    }

    func addReference() {
        edit { config in
            guard var presets = config.presets,
                  var preset = presets[self.selectedPreset]
            else { return }
            var models = preset.referenceModels ?? []
            models.append(MoaModelSlot())
            preset.referenceModels = models
            presets[self.selectedPreset] = preset
            config.presets = presets
        }
    }

    func removeReference(at index: Int) {
        edit { config in
            guard var presets = config.presets,
                  var preset = presets[self.selectedPreset]
            else { return }
            var models = preset.referenceModels ?? []
            guard models.indices.contains(index) else { return }
            models.remove(at: index)
            preset.referenceModels = models
            presets[self.selectedPreset] = preset
            config.presets = presets
        }
    }

    func setDegradedPolicy(_ policy: String) {
        edit { config in
            guard var presets = config.presets,
                  var preset = presets[self.selectedPreset]
            else { return }
            preset.degradedReferencePolicy = policy
            presets[self.selectedPreset] = preset
            config.presets = presets
        }
    }

    /// Make the edited preset the default one.
    ///
    /// The desktop saves this straight away, superseding any pending
    /// autosave: a preset name that is left out of the payload is deleted on
    /// the gateway, so the whole configuration goes out as it stands.
    func setDefaultPreset() {
        guard var config, !selectedPreset.isEmpty else { return }
        config.defaultPreset = selectedPreset
        self.config = config
        saveTask?.cancel()
        generation += 1
        let current = generation
        Task { await save(generation: current) }
    }

    /// Apply an edit and schedule the save.
    private func edit(_ mutate: (inout MoaConfig) -> Void) {
        guard var config else { return }
        mutate(&config)
        self.config = config
        scheduleSave()
    }


    private func scheduleSave() {
        saveTask?.cancel()
        generation += 1
        let current = generation
        saveTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(600))
            guard !Task.isCancelled else { return }
            await self?.save(generation: current)
        }
    }

    private func save(generation: Int) async {
        guard let config, config.isComplete else {
            // The configuration is not finished yet: the save waits for the
            // rest instead of sending a payload the gateway refuses.
            isPendingSave = true
            return
        }
        isPendingSave = false
        isSaving = true
        defer { isSaving = false }
        do {
            let saved = try await client.saveMoaModels(config)
            guard generation == self.generation else { return }
            self.config = saved
            notice = "已儲存混合代理設定。"
            errorMessage = nil
        } catch {
            guard generation == self.generation else { return }
            errorMessage = HermesStore.describe(error)
        }
    }
}
