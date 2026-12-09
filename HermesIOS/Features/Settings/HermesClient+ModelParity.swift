import Foundation

// MARK: - The recommended default model

/// `GET /api/model/recommended-default` — the model a freshly-authenticated
/// provider should start with.
///
/// For Nous the answer honours the free tier, so a free account gets a free
/// model rather than a paid default.
struct RecommendedDefaultModel: Codable, Hashable {
    var provider: String?
    var model: String?
    /// True/false for Nous (free vs paid tier); null for other providers.
    var freeTier: Bool?
}

// MARK: - Mixture-of-Agents presets

/// One model slot of a MoA preset.
struct MoaModelSlot: Codable, Hashable {
    var provider: String? = nil
    var model: String? = nil
    /// Round-tripped, not edited here.
    var reasoningEffort: String? = nil
    var enabled: Bool? = nil
}

/// One MoA preset: an aggregator and the reference models it reads.
struct MoaPreset: Codable, Hashable {
    var aggregator: MoaModelSlot? = nil
    var aggregatorTemperature: Double? = nil
    var degradedReferencePolicy: String? = nil
    var enabled: Bool? = nil
    var referenceModels: [MoaModelSlot]? = nil
    var referenceTemperature: Double? = nil
    /// Round-tripped, not edited here.
    var fanout: String? = nil
    var referenceTimeout: Double? = nil

    /// Whether every slot of this preset is filled in.
    ///
    /// The gateway refuses a half-filled preset with 422, and the desktop
    /// holds its autosave instead of "repairing" the payload
    /// (apps/desktop/src/app/settings/model-settings.tsx, `moaConfigComplete`).
    var isComplete: Bool {
        guard let aggregator,
              let models = referenceModels,
              !models.isEmpty
        else { return false }
        guard Self.isFilled(aggregator) else { return false }
        return models.allSatisfy { Self.isFilled($0) }
    }

    private static func isFilled(_ slot: MoaModelSlot) -> Bool {
        let provider = (slot.provider ?? "").trimmingCharacters(in: .whitespaces)
        let model = (slot.model ?? "").trimmingCharacters(in: .whitespaces)
        return !provider.isEmpty && !model.isEmpty
    }
}

/// `GET`/`PUT /api/model/moa` — the Mixture-of-Agents preset configuration.
///
/// The flat fields are the legacy single-preset shape; the gateway still
/// sends them next to the presets, so they are kept on the round trip.
struct MoaConfig: Codable, Hashable {
    var defaultPreset: String? = nil
    var activePreset: String? = nil
    var presets: [String: MoaPreset]? = nil
    var aggregator: MoaModelSlot? = nil
    var aggregatorTemperature: Double? = nil
    var degradedReferencePolicy: String? = nil
    var enabled: Bool? = nil
    var referenceModels: [MoaModelSlot]? = nil
    var referenceTemperature: Double? = nil
    var referenceTimeout: Double? = nil

    /// Whether every preset in the configuration is filled in.
    ///
    /// The autosave waits for this: a half-filled configuration is refused by
    /// the gateway with 422, so it is held rather than sent.
    var isComplete: Bool {
        guard let presets, !presets.isEmpty else { return false }
        return presets.values.allSatisfy { $0.isComplete }
    }
}

extension HermesClient {

    /// The model a freshly-authenticated provider should start with.
    ///
    /// The answer may be empty — the caller falls back to the provider's own
    /// first model (apps/desktop/src/api/models.ts).
    func recommendedDefaultModel(provider: String) async throws -> RecommendedDefaultModel {
        try await get(
            "/api/model/recommended-default",
            query: [URLQueryItem(name: "provider", value: provider)]
        )
    }

    /// The Mixture-of-Agents presets.
    func moaModels() async throws -> MoaConfig {
        try await get("/api/model/moa")
    }

    /// Save the Mixture-of-Agents presets.
    ///
    /// The gateway takes the whole configuration, so the edit is encoded and
    /// handed over as it stands — a preset that is left out of the payload is
    /// deleted on the gateway.
    func saveMoaModels(_ config: MoaConfig) async throws -> MoaConfig {
        // The body is the configuration as it stands, so it is encoded and
        // read back as it is: the decoder's snake_case strategy applies to
        // a keyed container, not to a dictionary's keys, so the keys stay
        // the names the gateway reads. A preset left out of the payload is
        // deleted there, so the whole configuration goes out together.
        let data = try HermesCoding.encoder.encode(config)
        let value = try HermesCoding.decoder.decode(HermesValue.self, from: data)
        guard case .object(let fields) = value else {
            throw HermesError.decoding("設定檔封存格式不正確")
        }
        struct Response: Decodable {
            var ok: Bool?
            var defaultPreset: String?
            var activePreset: String?
            var presets: [String: MoaPreset]?
            var aggregator: MoaModelSlot?
            var aggregatorTemperature: Double?
            var degradedReferencePolicy: String?
            var enabled: Bool?
            var referenceModels: [MoaModelSlot]?
            var referenceTemperature: Double?
            var referenceTimeout: Double?
        }
        let response: Response = try await put("/api/model/moa", body: fields)
        var saved = config
        saved.defaultPreset = response.defaultPreset ?? saved.defaultPreset
        saved.activePreset = response.activePreset ?? saved.activePreset
        saved.presets = response.presets ?? saved.presets
        saved.aggregator = response.aggregator ?? saved.aggregator
        saved.aggregatorTemperature = response.aggregatorTemperature ?? saved.aggregatorTemperature
        saved.degradedReferencePolicy = response.degradedReferencePolicy ?? saved.degradedReferencePolicy
        saved.enabled = response.enabled ?? saved.enabled
        saved.referenceModels = response.referenceModels ?? saved.referenceModels
        saved.referenceTemperature = response.referenceTemperature ?? saved.referenceTemperature
        saved.referenceTimeout = response.referenceTimeout ?? saved.referenceTimeout
        return saved
    }
}
