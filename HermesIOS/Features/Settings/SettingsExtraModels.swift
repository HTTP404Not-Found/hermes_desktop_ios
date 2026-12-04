import Foundation

// MARK: - OAuth catalog

/// `GET /api/providers/oauth` — the provider catalog with each one's status.
struct SettingsOAuthProviders: Codable, Hashable {
    var providers: [OAuthProviderInfo]?
}

// MARK: - Model assignment

/// `POST /api/model/set` — the general form, for the main slot and for one
/// auxiliary task. The gateway refuses an expensive model unless the answer
/// confirmed it, so the response carries the confirmation the screen asks for.
struct SettingsModelAssignmentResponse: Codable, Hashable {
    var ok: Bool?
    var scope: String?
    var provider: String?
    var model: String?
    var task: String?
    var confirmRequired: Bool?
    var confirmMessage: String?
    var staleAux: [String]?
}

// MARK: - Custom endpoints

/// One entry of `GET /api/providers/custom-endpoints`.
struct SettingsCustomEndpoint: Codable, Identifiable, Hashable {
    var id: String
    var name: String?
    var baseUrl: String?
    var model: String?
    var models: [String]?
    var apiMode: String?
    var contextLength: Int?
    var discoverModels: Bool?
    var hasApiKey: Bool?
    var apiKeyPreview: String?
    var isCurrent: Bool?
    var source: String?

    var displayName: String { name ?? id }
}

/// The endpoint list plus the one the gateway runs on right now.
struct SettingsCustomEndpoints: Codable, Hashable {
    struct Current: Codable, Hashable {
        var provider: String?
        var model: String?
        var baseUrl: String?
    }

    var endpoints: [SettingsCustomEndpoint]?
    var current: Current?
}

/// The body of a custom-endpoint write.
struct SettingsCustomEndpointUpdate: Codable, Hashable {
    var id: String?
    var name: String
    var baseUrl: String
    var model: String
    var apiKey: String?
    var apiMode: String?
    var models: [String]?
    var makeDefault: Bool?
}

/// `POST /api/providers/custom-endpoints/validate` — the model discovery a
/// base URL answers with.
struct SettingsCustomEndpointValidation: Codable, Hashable {
    var ok: Bool?
    var reachable: Bool?
    var message: String?
    var models: [String]?
    var resolvedBaseUrl: String?
}

// MARK: - Memory provider configuration

/// `GET /api/memory/providers/{provider}/config?surface=declared` — the field
/// descriptors an external memory backend publishes, so the form is generated
/// from the provider's own schema rather than hard-coded here.
struct SettingsMemoryProviderConfig: Codable, Hashable {
    struct Option: Codable, Hashable {
        var value: String?
        var label: String?
        var description: String?
    }

    struct Field: Codable, Hashable, Identifiable {
        var key: String
        var label: String?
        var kind: String?
        var description: String?
        var info: String?
        var group: String?
        var placeholder: String?
        var inline: Bool?
        var isSet: Bool?
        var value: String?
        var options: [Option]?

        var id: String { key }
        var displayLabel: String { label ?? key }
        /// A secret field is never echoed back by the gateway; it is write-only.
        var isSecret: Bool { kind == "secret" }
    }

    var name: String?
    var label: String?
    var docsUrl: String?
    var fields: [Field]?
}

// MARK: - Terminal backends

/// `GET /api/tools/terminal/backends` — where the agent's shell runs, with a
/// health probe per backend.
struct SettingsTerminalBackends: Codable, Hashable {
    struct Backend: Codable, Identifiable, Hashable {
        var name: String
        var label: String?
        var description: String?
        var active: Bool?
        var status: String?
        var detail: String?

        var id: String { name }
        var displayLabel: String { label ?? name }
    }

    var active: String?
    var backends: [Backend]?
}

// MARK: - Desktop plugins

/// `GET /api/desktop-plugins/list` — the plugin folders the gateway hosts.
struct SettingsDesktopPluginEntries: Codable, Hashable {
    struct Entry: Codable, Identifiable, Hashable {
        var name: String
        var path: String?
        var isDirectory: Bool?

        var id: String { name }
    }

    var entries: [Entry]?
}
