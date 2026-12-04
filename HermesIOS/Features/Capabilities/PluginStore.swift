import Foundation
import Observation
import SwiftUI

/// The installed plugins behind the phone's 外掛 screen.
///
/// The desktop's plugin list has no REST twin: it is the gateway's
/// `plugins.manage` action, so the phone speaks the same JSON-RPC.
@MainActor
@Observable
final class PluginStore {

    // MARK: - State

    private(set) var plugins: [PluginRow] = []
    private(set) var isLoading = false
    private(set) var errorMessage: String?
    /// The plugins a write is in flight for.
    private(set) var busyKeys: Set<String> = []
    private(set) var notice: String?
    /// The rows the last "update all" answered with.
    private(set) var updateResults: [PluginUpdateAllRow] = []
    /// The rows the last update check answered with.
    private(set) var checkResults: [PluginCheckRow] = []
    /// The plugins a bulk update left for the user to look at.
    private(set) var skipped: [PluginUpdateAllSkip] = []

    @ObservationIgnored private let client = HermesClient()
    @ObservationIgnored private var settings: AppSettings?

    // MARK: - Reading

    func configure(_ settings: AppSettings) async {
        self.settings = settings
        await client.configure(baseURL: settings.normalizedServerURL, apiKey: settings.apiKey)
        await MarketplaceGateway.shared.configure(
            baseURL: settings.normalizedServerURL,
            token: settings.apiKey
        )
    }

    func load(_ settings: AppSettings) async {
        await configure(settings)
        isLoading = true
        errorMessage = nil
        defer { isLoading = false }

        do {
            let result: PluginsManageResult = try await MarketplaceGateway.shared.call(
                "plugins.manage",
                ["action": .string("list")],
                as: PluginsManageResult.self
            )
            plugins = (result.plugins ?? []).map { $0.toRow() }
        } catch {
            plugins = []
            errorMessage = MarketplaceRPC.describe(error, feature: "外掛清單")
        }
    }

    func plugin(named name: String) -> PluginRow? {
        plugins.first { $0.name == name || $0.catalogName == name }
    }

    func plugin(keyed key: String) -> PluginRow? {
        plugins.first { $0.key == key }
    }

    /// The plugins an update is waiting for.
    var updatablePlugins: [PluginRow] {
        plugins.filter { $0.updateAvailable }
    }

    // MARK: - Writing

    /// Switch one plugin on or off.
    func setEnabled(_ plugin: PluginRow, enabled: Bool) async {
        busyKeys.insert(plugin.id)
        defer { busyKeys.remove(plugin.id) }

        do {
            let result: PluginsManageResult = try await MarketplaceGateway.shared.call(
                "plugins.manage",
                [
                    "action": .string("toggle"),
                    "key": .string(plugin.key.isEmpty ? plugin.name : plugin.key),
                    "enable": .bool(enabled),
                ],
                as: PluginsManageResult.self
            )
            guard result.ok == true else {
                errorMessage = result.error ?? "這個外掛沒有回應切換結果。"
                return
            }
            if let refreshed = result.plugin {
                apply(refreshed.toRow())
            }
            notice = enabled ? "已啟用 \(plugin.displayName)" : "已停用 \(plugin.displayName)"
        } catch {
            errorMessage = MarketplaceRPC.describe(error, feature: "切換 \(plugin.displayName)")
        }
    }

    /// Update one plugin to its catalogue version.
    func update(_ plugin: PluginRow) async {
        busyKeys.insert(plugin.id)
        defer { busyKeys.remove(plugin.id) }

        do {
            let result: PluginsManageResult = try await MarketplaceGateway.shared.call(
                "plugins.manage",
                [
                    "action": .string("update"),
                    "name": .string(plugin.name),
                ],
                as: PluginsManageResult.self
            )
            if result.ok == false {
                errorMessage = result.error ?? "這個外掛沒有回應更新結果。"
                return
            }
            notice = result.unchanged == true
                ? "\(plugin.displayName) 已經是最新版本。"
                : "\(plugin.displayName) 已更新。"
            await reload()
        } catch {
            errorMessage = MarketplaceRPC.describe(error, feature: "更新 \(plugin.displayName)")
        }
    }

    /// Remove an installed plugin.
    func remove(_ plugin: PluginRow) async {
        busyKeys.insert(plugin.id)
        defer { busyKeys.remove(plugin.id) }

        do {
            let result: PluginsManageResult = try await MarketplaceGateway.shared.call(
                "plugins.manage",
                [
                    "action": .string("remove"),
                    "name": .string(plugin.name),
                ],
                as: PluginsManageResult.self
            )
            guard result.ok == true else {
                errorMessage = result.error ?? "這個外掛沒有回應移除結果。"
                return
            }
            plugins.removeAll { $0.id == plugin.id }
            notice = "已移除 \(plugin.displayName)"
        } catch {
            errorMessage = MarketplaceRPC.describe(error, feature: "移除 \(plugin.displayName)")
        }
    }

    /// Update every plugin the catalogue offers a newer version of.
    func updateAll() async {
        busyKeys.insert("*")
        defer { busyKeys.remove("*") }

        do {
            let result: PluginsManageResult = try await MarketplaceGateway.shared.call(
                "plugins.manage",
                ["action": .string("update_all")],
                as: PluginsManageResult.self
            )
            updateResults = result.results ?? []
            skipped = result.skipped ?? []
            let updated = updateResults.filter { $0.status == "updated" }.count
            notice = updated > 0 ? "已更新 \(updated) 個外掛。" : "沒有可更新的外掛。"
            await reload()
        } catch {
            errorMessage = MarketplaceRPC.describe(error, feature: "批次更新")
        }
    }

    /// Ask the backend which plugins have a newer version. Nothing is applied.
    func check() async {
        busyKeys.insert("*")
        defer { busyKeys.remove("*") }

        do {
            let result: PluginsManageResult = try await MarketplaceGateway.shared.call(
                "plugins.manage",
                ["action": .string("check")],
                as: PluginsManageResult.self
            )
            checkResults = result.checkResults ?? []
            if let refreshed = result.plugins {
                plugins = refreshed.map { $0.toRow() }
            }
            let count = checkResults.filter { $0.updateAvailable == true }.count
            notice = count > 0 ? "\(count) 個外掛有可用更新。" : "所有外掛都是最新版本。"
        } catch {
            errorMessage = MarketplaceRPC.describe(error, feature: "檢查更新")
        }
    }

    /// Install one plugin from the catalogue.
    func install(catalogName: String) async -> Bool {
        busyKeys.insert("install:\(catalogName)")
        defer { busyKeys.remove("install:\(catalogName)") }

        do {
            let result: PluginsManageResult = try await MarketplaceGateway.shared.call(
                "plugins.manage",
                [
                    "action": .string("install"),
                    "catalog_name": .string(catalogName),
                ],
                as: PluginsManageResult.self
            )
            guard result.ok == true else {
                errorMessage = result.error ?? "這個外掛沒有回應安裝結果。"
                return false
            }
            notice = "已安裝 \(result.pluginName ?? catalogName)"
            await reload()
            return true
        } catch {
            errorMessage = MarketplaceRPC.describe(error, feature: "安裝 \(catalogName)")
            return false
        }
    }

    private func reload() async {
        guard let settings else { return }
        do {
            let result: PluginsManageResult = try await MarketplaceGateway.shared.call(
                "plugins.manage",
                ["action": .string("list")],
                as: PluginsManageResult.self
            )
            plugins = (result.plugins ?? []).map { $0.toRow() }
        } catch {
            errorMessage = MarketplaceRPC.describe(error, feature: "外掛清單")
        }
    }

    private func apply(_ row: PluginRow) {
        if let index = plugins.firstIndex(where: { $0.id == row.id }) {
            plugins[index] = row
        } else {
            plugins.append(row)
        }
    }

    func clearError() {
        errorMessage = nil
    }

    func clearNotice() {
        notice = nil
    }
}
