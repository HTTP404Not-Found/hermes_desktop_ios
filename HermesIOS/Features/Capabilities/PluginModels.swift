import Foundation
import SwiftUI

// MARK: - Installed plugin

/// One installed plugin, as the gateway's plugin list reports it.
struct PluginRow: Identifiable, Hashable {
    var name: String
    /// The canonical key the backend toggles by. Bare names collide across
    /// category folders, which is why the backend moved to key addressing.
    var key: String
    var version: String
    var details: String
    var source: String
    var status: String
    var portable: Bool
    var installDir: String
    var hasDesktopHalf: Bool
    var servers: [PluginServerRow]
    var catalogName: String?
    var catalogTier: String?
    var installedSha: String?
    var catalogSha: String?
    var catalogVersion: String?
    var updateAvailable: Bool
    var updateTarget: String?
    var pinnedSha: String?
    var settingsSchema: [PluginSettingField]
    var tools: [String]

    var id: String { key.isEmpty ? name : key }

    var displayName: String { name.isEmpty ? key : name }

    /// The trust tier the catalogue gives this plugin.
    var tierLabel: String {
        switch catalogTier ?? "" {
        case "official", "bundled": return "官方"
        case "verified": return "已驗證"
        default: return "社群"
        }
    }

    var tint: Color {
        switch catalogTier ?? "" {
        case "official", "bundled": return Primitive.blue
        case "verified": return Primitive.greenDeep
        default: return Primitive.orangeDeep
        }
    }

    var stateLabel: String {
        switch status {
        case "enabled", "active": return "已啟用"
        case "disabled": return "已停用"
        case "error", "failed": return "發生錯誤"
        default: return status.isEmpty ? "狀態不明" : status
        }
    }
}

/// One MCP server an installed plugin brought.
struct PluginServerRow: Identifiable, Hashable {
    var name: String
    var state: String
    var sentence: String

    var id: String { name }

    var stateLabel: String {
        switch state {
        case "connected": return "已連結"
        case "app_not_running": return "應用程式未執行"
        case "hermes_not_connected": return "Hermes 未連結"
        case "endpoint_unavailable": return "端點無法使用"
        case "no_interactive_session": return "沒有可用的互動工作階段"
        case "version_too_old": return "版本太舊"
        case "missing_app": return "缺少應用程式"
        case "unsupported_gpu": return "不支援這個 GPU"
        default: return "狀態不明"
        }
    }
}

/// One setting a plugin declares.
struct PluginSettingField: Identifiable, Hashable {
    var key: String
    var type: String
    var label: String
    var details: String
    var required: Bool
    var value: FlexibleValue?
    var defaultValue: FlexibleValue?
    var choices: [String]?
    var env: String?
    var hasValue: Bool?

    var id: String { key }

    var displayValue: String {
        if let value, let text = value.string, !text.isEmpty { return text }
        if let defaultValue, let text = defaultValue.string, !text.isEmpty { return text }
        if hasValue == true { return "已設定" }
        return "未設定"
    }
}

// MARK: - Gateway payloads

struct AgentPluginRow: Decodable {
    var name: String
    var key: String?
    var version: String?
    var description: String?
    var source: String?
    var status: String?
    var portable: Bool?
    var installDir: String?
    var hasDesktopHalf: Bool?
    var servers: [PluginServerRowPayload]?
    var catalogName: String?
    var catalogTier: String?
    var installedSha: String?
    var catalogSha: String?
    var catalogVersion: String?
    var updateAvailable: Bool?
    var updateTarget: String?
    var pinnedSha: String?
    var settingsSchema: [PluginSettingFieldPayload]?
    var tools: [String]?
}

struct PluginServerRowPayload: Decodable {
    var name: String
    var state: String?
    var sentence: String?
}

struct PluginSettingFieldPayload: Decodable {
    var key: String
    var type: String?
    var label: String?
    var description: String?
    var required: Bool?
    var value: FlexibleValue?
    var `default`: FlexibleValue?
    var choices: [String]?
    var env: String?
    var hasValue: Bool?
}

struct PluginsManageResult: Decodable {
    var plugins: [AgentPluginRow]?
    var userCount: Int?
    var bundledCount: Int?
    var ok: Bool?
    var unchanged: Bool?
    var restartRequired: Bool?
    var gatewayReloaded: Bool?
    var name: String?
    var pluginName: String?
    var error: String?
    var plugin: AgentPluginRow?
    var results: [PluginUpdateAllRow]?
    var skipped: [PluginUpdateAllSkip]?
    var checkResults: [PluginCheckRow]?
    var warnings: [String]?
}

struct PluginUpdateAllRow: Decodable, Identifiable, Hashable {
    var name: String
    var status: String
    var detail: String?

    var id: String { name }

    var statusLabel: String {
        switch status {
        case "updated": return "已更新"
        case "current": return "已是最新"
        case "failed": return "失敗"
        case "needs_review": return "需要確認"
        default: return status
        }
    }
}

struct PluginUpdateAllSkip: Decodable, Identifiable, Hashable {
    var name: String
    var reason: String?

    var id: String { name }
}

struct PluginCheckRow: Decodable, Identifiable, Hashable {
    var name: String
    var className: String?
    var current: String?
    var latest: String?
    var updateAvailable: Bool?
    var needsFixing: String?
    var minHermes: String?
    var reason: String?

    var id: String { name }
}

extension AgentPluginRow {
    func toRow() -> PluginRow {
        PluginRow(
            name: name,
            key: key ?? name,
            version: version ?? "",
            details: description ?? "",
            source: source ?? "",
            status: status ?? "",
            portable: portable ?? false,
            installDir: installDir ?? "",
            hasDesktopHalf: hasDesktopHalf ?? false,
            servers: (servers ?? []).map {
                PluginServerRow(name: $0.name, state: $0.state ?? "unknown", sentence: $0.sentence ?? "")
            },
            catalogName: catalogName,
            catalogTier: catalogTier,
            installedSha: installedSha,
            catalogSha: catalogSha,
            catalogVersion: catalogVersion,
            updateAvailable: updateAvailable ?? false,
            updateTarget: updateTarget,
            pinnedSha: pinnedSha,
            settingsSchema: (settingsSchema ?? []).map {
                PluginSettingField(
                    key: $0.key,
                    type: $0.type ?? "string",
                    label: $0.label ?? $0.key,
                    details: $0.description ?? "",
                    required: $0.required ?? false,
                    value: $0.value,
                    defaultValue: $0.`default`,                    choices: $0.choices,
                    env: $0.env,
                    hasValue: $0.hasValue
                )
            },
            tools: tools ?? []
        )
    }
}
