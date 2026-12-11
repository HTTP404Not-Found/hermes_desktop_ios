import Foundation
import Observation

/// The gateway's config record and the schema that describes it.
///
/// The desktop renders its config pages from `GET /api/config/schema`, and so
/// does the phone: a field this gateway version does not know is never
/// offered, and a `select` offers exactly the options that version declares.
/// The record itself is the raw key → value map, because the settings screens
/// reach fields the shared `HermesConfig` does not carry.
@MainActor
@Observable
final class SettingsStore {

    private(set) var record: [String: FlexibleValue] = [:]
    private(set) var schema: SettingsConfigSchema?
    private(set) var isLoading = false
    private(set) var isSaving = false
    private(set) var errorMessage: String?
    /// The path of the last field that saved, so a row can show its result.
    private(set) var savedPath: String?

    @ObservationIgnored private let client = HermesClient()
    @ObservationIgnored private var baseURL: URL?
    @ObservationIgnored private var apiKey: String = ""

    /// The profile the shared config is read from and written to.
    ///
    /// The desktop writes the shared config into the active profile's scope
    /// (apps/desktop/src/app/settings/appearance-settings.tsx, the
    /// `writeScope` of the config record); the phone follows the same rule,
    /// so the switch on screen and the record the gateway keeps are the same
    /// one.
    private(set) var profileName: String?

    func configure(with settings: AppSettings) async {
        baseURL = settings.normalizedServerURL
        apiKey = settings.apiKey
        await client.configure(baseURL: settings.normalizedServerURL, apiKey: settings.apiKey)
    }

    /// Point the shared config at a profile. It rides on every request as
    /// `?profile=`, so the record read and the record written are the same.
    func setProfile(_ name: String?) async {
        profileName = name
        await client.setProfile(name)
    }

    // MARK: - Loading

    func load() async {
        isLoading = true
        errorMessage = nil
        defer { isLoading = false }
        do {
            async let recordTask: [String: FlexibleValue] = client.configRecord()
            async let schemaTask: SettingsConfigSchema = client.configSchema()
            let (record, schema) = try await (recordTask, schemaTask)
            self.record = record
            self.schema = schema
        } catch {
            errorMessage = HermesStore.describe(error)
        }
    }

    // MARK: - Reading

    /// The value at a dotted config path.
    func value(at path: String) -> FlexibleValue? {
        var current: FlexibleValue = .object(record)
        for part in path.split(separator: ".") {
            guard case .object(let fields) = current,
                  let next = fields[String(part)]
            else { return nil }
            current = next
        }
        return current
    }

    func string(at path: String) -> String? {
        guard let value = value(at: path) else { return nil }
        switch value {
        case .string(let text): return text
        case .number(let number): return number == number.rounded() ? String(Int(number)) : String(number)
        case .bool(let flag): return String(flag)
        default: return nil
        }
    }

    func bool(at path: String) -> Bool? {
        guard let value = value(at: path) else { return nil }
        switch value {
        case .bool(let flag): return flag
        case .number(let number): return number != 0
        default: return nil
        }
    }

    func number(at path: String) -> Double? {
        guard let value = value(at: path) else { return nil }
        switch value {
        case .number(let number): return number
        case .string(let text): return Double(text)
        default: return nil
        }
    }

    /// The list at a config path — `fallback_providers` and `toolsets` are the
    /// two the settings screens edit.
    func list(at path: String) -> [FlexibleValue]? {
        guard case .array(let items)? = value(at: path) else { return nil }
        return items
    }

    // MARK: - Writing

    /// Write one config path. The gateway deep-merges the record, so a leaf
    /// may be sent on its own.
    @discardableResult
    func set(_ path: String, to value: HermesValue) async -> Bool {
        isSaving = true
        defer { isSaving = false }
        do {
            try await client.saveSettingsConfig(SettingsStore.payload(path: path, value: value))
            record = SettingsStore.merge(record, path: path, value: FlexibleValue(wire: value))
            errorMessage = nil
            savedPath = path
            return true
        } catch {
            errorMessage = HermesStore.describe(error)
            return false
        }
    }

    /// Write a whole record — the import and reset paths.
    @discardableResult
    func replaceRecord(with record: [String: HermesValue]) async -> Bool {
        isSaving = true
        defer { isSaving = false }
        do {
            try await client.saveSettingsConfig(record)
            self.record = record.mapValues { FlexibleValue(wire: $0) }
            errorMessage = nil
            savedPath = nil
            return true
        } catch {
            errorMessage = HermesStore.describe(error)
            return false
        }
    }

    /// The gateway's own defaults — what a reset writes back.
    func defaults() async -> [String: HermesValue]? {
        do {
            let record = try await client.configDefaults()
            errorMessage = nil
            return record.mapValues { HermesValue(flexible: $0) }
        } catch {
            errorMessage = HermesStore.describe(error)
            return nil
        }
    }

    /// The record as it can be shared off the phone.
    func exportData() -> Data? {
        let payload = record.mapValues { HermesValue(flexible: $0) }
        return try? HermesCoding.encoder.encode(payload)
    }

    /// Read a shared record back.
    func importData(_ data: Data) async -> Bool {
        guard let decoded = try? HermesCoding.decoder.decode([String: HermesValue].self, from: data) else {
            errorMessage = "這個檔案不是 Hermes 設定檔。"
            return false
        }
        return await replaceRecord(with: decoded)
    }

    // MARK: - Credentials

    /// Remove a stored credential. The gateway reads the key from the request
    /// body, so the call needs the credentials the store was configured with.
    func deleteEnvVar(key: String) async -> Bool {
        guard let baseURL else {
            errorMessage = HermesError.notConfigured.errorDescription
            return false
        }
        do {
            try await client.deleteEnvVar(key: key, baseURL: baseURL, apiKey: apiKey)
            errorMessage = nil
            return true
        } catch {
            errorMessage = HermesStore.describe(error)
            return false
        }
    }

    func revealEnvVar(key: String) async -> String? {
        do {
            let value = try await client.revealEnvVar(key: key)
            errorMessage = nil
            return value
        } catch {
            errorMessage = HermesStore.describe(error)
            return nil
        }
    }

    // MARK: - Helpers

    /// The nested body a dotted path needs.
    static func payload(path: String, value: HermesValue) -> [String: HermesValue] {
        nest(path.split(separator: ".").map(String.init), value)
    }

    private static func nest(_ parts: [String], _ value: HermesValue) -> [String: HermesValue] {
        guard let head = parts.first else { return [:] }
        guard parts.count > 1 else { return [head: value] }
        return [head: .object(nest(Array(parts.dropFirst()), value))]
    }

    /// The same write, applied to the record the phone holds.
    static func merge(
        _ record: [String: FlexibleValue],
        path: String,
        value: FlexibleValue
    ) -> [String: FlexibleValue] {
        let parts = path.split(separator: ".").map(String.init)
        guard let head = parts.first else { return record }
        var copy = record
        guard parts.count > 1 else {
            copy[head] = value
            return copy
        }
        let child = copy[head] ?? .object([:])
        guard case .object(let fields) = child else { return copy }
        copy[head] = .object(merge(fields, path: parts.dropFirst().joined(separator: "."), value: value))
        return copy
    }
}

// MARK: - Value bridging

extension FlexibleValue {
    /// The gateway's wire value, as the shared model spells it.
    init(wire value: HermesValue) {
        switch value {
        case .string(let text): self = .string(text)
        case .number(let number): self = .number(number)
        case .bool(let flag): self = .bool(flag)
        case .array(let items): self = .array(items.map { FlexibleValue(wire: $0) })
        case .object(let fields): self = .object(fields.mapValues { FlexibleValue(wire: $0) })
        case .null: self = .null
        }
    }
}

extension HermesValue {
    /// The shared model's wire value, as the config record spells it.
    init(flexible value: FlexibleValue) {
        switch value {
        case .string(let text): self = .string(text)
        case .number(let number): self = .number(number)
        case .bool(let flag): self = .bool(flag)
        case .array(let items): self = .array(items.map { HermesValue(flexible: $0) })
        case .object(let fields): self = .object(fields.mapValues { HermesValue(flexible: $0) })
        case .null: self = .null
        }
    }
}
