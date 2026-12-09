import Foundation
import Observation
import SwiftUI

/// The browsable catalogue of installable skills and plugins.
///
/// The catalogue itself is a published JSON snapshot, not a gateway
/// endpoint; the install goes through the gateway the way the desktop's
/// catalogue does.
@MainActor
@Observable
final class CatalogStore {

    // MARK: - State

    private(set) var kind: CatalogKind = .plugins
    private(set) var entries: [CatalogEntry] = []
    private(set) var isLoading = false
    private(set) var errorMessage: String?
    private(set) var notice: String?
    /// The entries a write is in flight for.
    private(set) var busyIDs: Set<String> = []
    /// The installed skills, by the name the gateway lists them under.
    private(set) var installedSkillNames: Set<String> = []
    /// The installed plugins, by catalogue and package name.
    private(set) var installedPluginNames: Set<String> = []
    /// The catalogue entries the gateway reports an update for.
    private(set) var updatableIDs: Set<String> = []

    // MARK: - Skill hub state

    /// Whether this gateway serves the skill hub at all. An older gateway
    /// answers 404 (or the dashboard's HTML), and the hub then stays hidden.
    private(set) var hubSupport: HubSupport = .unknown
    /// The sources the gateway is connected to.
    private(set) var hubSources: [SkillHubSource] = []
    /// Whether the central index answers.
    private(set) var hubIndexAvailable = false
    /// The index's featured skills, shown before the reader searches.
    private(set) var hubFeatured: [SkillHubResult] = []
    /// The hub skills that are already installed, by identifier.
    private(set) var hubInstalled: [String: SkillHubInstalledEntry] = [:]
    /// The last search's hits.
    private(set) var hubResults: [SkillHubResult] = []
    /// How many hits each source contributed.
    private(set) var hubSourceCounts: [String: Int] = [:]
    /// The sources that ran out of time.
    private(set) var hubTimedOut: [String] = []
    /// How long the last search took.
    private(set) var hubSearchMilliseconds: Int?
    /// Whether a search is running.
    private(set) var isSearchingHub = false
    /// Whether a search has run at all.
    private(set) var hasSearchedHub = false
    /// The optional skills that ship with Hermes but install on demand.
    private(set) var officialSkills: [OfficialSkillInfo] = []
    /// The SKILL.md preview being shown, and the skill it belongs to.
    private(set) var hubPreview: SkillHubPreview?
    private(set) var hubPreviewError: String?
    private(set) var isLoadingPreview = false
    /// The security scan being shown, and the skill it belongs to.
    private(set) var hubScan: SkillHubScanResult?
    private(set) var hubScanError: String?
    private(set) var isScanning = false
    /// The hub installs that are in flight, by identifier.
    private(set) var busyHubIdentifiers: Set<String> = []
    /// The one-time note that this gateway is too old for the hub.
    private(set) var hubUnsupportedNotice: String?
    /// A hub failure of its own — a search, a preview or a scan. It never
    /// touches the catalogue's own error, so the market keeps working.
    private(set) var hubErrorMessage: String?
    /// The skill the loaded preview belongs to.
    private(set) var hubPreviewIdentifier: String?
    /// The skill the loaded scan belongs to.
    private(set) var hubScanIdentifier: String?

    /// The rows the list shows. The feed is an order of magnitude larger than
    /// a phone screen, so the filter runs once per change rather than once
    /// per render.
    private(set) var filtered: [CatalogEntry] = []
    /// The curated picks the carousel shows.
    private(set) var featured: [CatalogEntry] = []
    /// The source rows the filter sheet lists.
    private(set) var sourceFacets: [(value: String, count: Int)] = []
    /// The category rows the filter sheet lists.
    private(set) var categoryFacets: [(value: String, label: String, count: Int)] = []
    /// The most common tags, plus whatever the user already selected.
    private(set) var tagFacets: [(value: String, count: Int)] = []

    var facets = CatalogFacets() {
        didSet { recompute() }
    }
    var sort: CatalogSort = .discover {
        didSet { recompute() }
    }
    var query = "" {
        didSet { recompute() }
    }

    @ObservationIgnored private let client = HermesClient()
    @ObservationIgnored private var settings: AppSettings?
    @ObservationIgnored private var loadedKinds: Set<CatalogKind> = []

    /// The published snapshot's home. The desktop fetches the same two files.
    private static let catalogBase = URL(string: "https://nousresearch.github.io/hermes-agent/docs/api")!

    // MARK: - Loading

    func configure(_ settings: AppSettings) async {
        self.settings = settings
        await client.configure(baseURL: settings.normalizedServerURL, apiKey: settings.apiKey)
        // The hub has its own door, so it is pointed at the same gateway
        // here — one place, so the two never drift apart.
        await SkillHubREST.shared.configure(
            baseURL: settings.normalizedServerURL,
            apiKey: settings.apiKey
        )
        await MarketplaceGateway.shared.configure(
            baseURL: settings.normalizedServerURL,
            token: settings.apiKey
        )
    }

    /// Read the catalogue and the installed state the filters compare against.
    func load(_ settings: AppSettings, kind: CatalogKind? = nil) async {
        await configure(settings)
        let wanted = kind ?? self.kind
        let changed = wanted != self.kind
        self.kind = wanted

        isLoading = true
        errorMessage = nil
        defer { isLoading = false }

        if loadedKinds.contains(wanted) {
            await loadInstalled()
            return
        }

        // The other catalogue's rows would answer under the new kind's label
        // while this one downloads, so they go first.
        if changed {
            entries = []
            filtered = []
            featured = []
            sourceFacets = []
            categoryFacets = []
            tagFacets = []
        }

        do {
            var request = URLRequest(url: Self.catalogBase.appendingPathComponent(wanted.fileName))
            request.cachePolicy = .returnCacheDataElseLoad
            request.timeoutInterval = wanted == .skills ? 300 : 120

            let (data, response) = try await HermesUncachedSession.shared.data(for: request)
            if let http = response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
                throw HermesError.server(status: http.statusCode, body: "")
            }

            entries = try CatalogParser.entries(from: data, kind: wanted)
            loadedKinds.insert(wanted)
            recomputeFacets()
            recompute()
            await loadInstalled()
        } catch {
            entries = []
            filtered = []
            featured = []
            errorMessage = Self.describe(error)
        }
    }

    /// Re-read the catalogue from the network, ignoring the cache.
    func reload(_ settings: AppSettings) async {
        loadedKinds.remove(kind)
        await load(settings, kind: kind)
    }

    /// The installed state the "installed" filter and the install button read.
    private func loadInstalled() async {
        if kind == .skills {
            let skills = (try? await client.skills()) ?? []
            installedSkillNames = Set(skills.map(\.name))
            // The update sweep walks every source, so it needs the hub's
            // own 120-second budget rather than the shared client's 30.
            let updates = (try? await SkillHubREST.shared.updates()) ?? []
            updatableIDs = Set(
                updates.compactMap { update -> String? in
                    guard let identifier = update.identifier ?? update.name else { return nil }
                    return "skills:\(identifier)"
                }
            )
        } else {
            installedPluginNames = []
            updatableIDs = []
            if let result: PluginsManageResult = try? await MarketplaceGateway.shared.call(
                "plugins.manage",
                ["action": .string("list")],
                as: PluginsManageResult.self
            ) {
                let rows = (result.plugins ?? []).map { $0.toRow() }
                installedPluginNames = Set(rows.flatMap { [$0.name, $0.catalogName ?? ""] })
                updatableIDs = Set(rows.filter { $0.updateAvailable }.map { "plugins:\($0.catalogName ?? $0.name)" })
            }
        }
        // The installed state is part of the filter, so the rows change with it.
        recompute()
    }

    // MARK: - Filtering

    /// Run the filter and the sort once, and keep the result. The catalogue
    /// is far too large to re-derive on every render.
    private func recompute() {
        let needle = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let base = entries.filter { entry in
            if !facets.sources.isEmpty, !facets.sources.contains(entry.source) { return false }
            if !facets.categories.isEmpty, !facets.categories.contains(entry.category) { return false }
            if !facets.tags.isEmpty, !facets.tags.contains(where: { entry.tags.contains($0) }) { return false }
            if facets.installedOnly, !isInstalled(entry) { return false }
            if facets.updatesOnly, !updatableIDs.contains(entry.id) { return false }
            if !needle.isEmpty, !entry.searchText.contains(needle) { return false }
            return true
        }
        filtered = sorted(base)
    }

    /// The rows the filter sheet offers. They only change when the catalogue
    /// does, so they are built once per load.
    private func recomputeFacets() {
        featured = entries
            .filter { ($0.featured ?? 0) > 0 }
            .sorted { ($0.featured ?? 0) < ($1.featured ?? 0) }
            .prefix(12)
            .map { $0 }

        var sourceCounts: [String: Int] = [:]
        var categoryCounts: [String: (String, Int)] = [:]
        var tagCounts: [String: Int] = [:]

        for entry in entries {
            sourceCounts[entry.source, default: 0] += 1
            let existing = categoryCounts[entry.category]
            categoryCounts[entry.category] = (existing?.0 ?? entry.categoryLabel, (existing?.1 ?? 0) + 1)
            for tag in Set(entry.tags) {
                tagCounts[tag, default: 0] += 1
            }
        }

        sourceFacets = sourceCounts
            .map { (value: $0.key, count: $0.value) }
            .sorted { lhs, rhs in
                if lhs.value == "built-in" { return false }
                if rhs.value == "built-in" { return true }
                return lhs.count > rhs.count
            }

        categoryFacets = categoryCounts
            .map { (value: $0.key, label: $0.value.0, count: $0.value.1) }
            .sorted { $0.count > $1.count }

        let ranked = tagCounts.sorted { $0.value > $1.value }
        let shown = Set(ranked.prefix(24).map(\.key)).union(facets.tags)
        tagFacets = ranked.filter { shown.contains($0.key) }.map { (value: $0.key, count: $0.value) }
    }

    private func sorted(_ list: [CatalogEntry]) -> [CatalogEntry] {
        switch sort {
        case .discover:
            return list
        case .stars:
            return list.sorted { ($0.stars ?? -1) > ($1.stars ?? -1) }
        case .newest:
            return list.sorted { ($0.addedAt ?? "") > ($1.addedAt ?? "") }
        case .updated:
            return list.sorted { ($0.updatedAt ?? "") > ($1.updatedAt ?? "") }
        case .name:
            return list.sorted { $0.displayName.localizedCompare($1.displayName) == .orderedAscending }
        }
    }

    /// Whether the entry is already on this machine.
    func isInstalled(_ entry: CatalogEntry) -> Bool {
        switch entry.kind {
        case .plugins:
            return installedPluginNames.contains(entry.name)
                || installedPluginNames.contains(entry.identifier)
        case .skills:
            if let identifier = entry.installIdentifier {
                if installedSkillNames.contains(identifier) { return true }
                let leaf = identifier.split(separator: "/").last.map(String.init) ?? identifier
                if installedSkillNames.contains(leaf) { return true }
            }
            return installedSkillNames.contains(entry.name)
        }
    }

    /// Whether the gateway reports a newer version for the entry.
    func hasUpdate(_ entry: CatalogEntry) -> Bool {
        updatableIDs.contains(entry.id)
    }

    // MARK: - Installing

    /// Install one catalogue entry.
    func install(_ entry: CatalogEntry) async {
        guard entry.isInstallable else {
            errorMessage = "這個項目沒有可安裝的來源。"
            return
        }
        busyIDs.insert(entry.id)
        defer { busyIDs.remove(entry.id) }

        do {
            switch entry.kind {
            case .plugins:
                let result: PluginsManageResult = try await MarketplaceGateway.shared.call(
                    "plugins.manage",
                    [
                        "action": .string("install"),
                        "catalog_name": .string(entry.name),
                    ],
                    as: PluginsManageResult.self
                )
                guard result.ok == true else {
                    errorMessage = result.error ?? "這個外掛沒有回應安裝結果。"
                    return
                }
                notice = "已安裝 \(entry.displayName)"
            case .skills:
                guard let identifier = entry.installIdentifier else {
                    errorMessage = "這個技能沒有可安裝的來源。"
                    return
                }
                guard let action = try await client.installSkillHub(identifier: identifier) else {
                    errorMessage = "gateway 沒有回應安裝工作。"
                    return
                }
                await tail(action: action)
                notice = "已安裝 \(entry.displayName)"
            }
            await loadInstalled()
        } catch {
            errorMessage = Self.describe(error)
        }
    }

    /// Remove an installed skill. Plugins are removed from the 外掛 screen,
    /// where the gateway's own removal lives.
    func uninstall(_ entry: CatalogEntry) async {
        guard entry.kind == .skills else { return }
        busyIDs.insert(entry.id)
        defer { busyIDs.remove(entry.id) }

        do {
            try await client.uninstallSkillHub(name: entry.name)
            notice = "已移除 \(entry.displayName)"
            await loadInstalled()
        } catch {
            errorMessage = Self.describe(error)
        }
    }

    /// Update every installed hub skill.
    func updateAllSkills() async {
        busyIDs.insert("*")
        defer { busyIDs.remove("*") }

        do {
            guard let action = try await client.updateSkillHub() else {
                errorMessage = "gateway 沒有回應更新工作。"
                return
            }
            await tail(action: action)
            notice = "技能已更新。"
            await loadInstalled()
        } catch {
            errorMessage = Self.describe(error)
        }
    }

    // MARK: - Skill hub

    /// Ask the gateway whether it serves the hub, and load the landing data
    /// if it does.
    ///
    /// A gateway that predates the hub answers 404 or the dashboard's HTML.
    /// That is not an error the reader can act on, so the hub simply stays
    /// hidden and the published catalogue carries on working.
    func probeHubSupport(_ settings: AppSettings) async {
        await configure(settings)
        do {
            let response = try await SkillHubREST.shared.sources()
            hubSupport = .available
            hubSources = response.sources ?? []
            hubIndexAvailable = response.indexAvailable ?? false
            hubFeatured = response.featured ?? []
            hubInstalled = response.installed ?? [:]
            // The optional skills are a local scan on the gateway, so they
            // come back fast and are worth having with the landing data.
            await loadOfficialSkills()
        } catch {
            hubSupport = .unsupported
            hubUnsupportedNotice = "這個閘道版本不支援技能市集搜尋。"
        }
    }

    /// Search the hub. The reader asks for it — an empty query is never sent.
    func searchHub(query: String) async {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }

        isSearchingHub = true
        hasSearchedHub = true
        hubErrorMessage = nil
        let started = Date()
        defer { isSearchingHub = false }

        do {
            let response = try await SkillHubREST.shared.search(query: trimmed)
            hubResults = response.results ?? []
            hubSourceCounts = response.sourceCounts ?? [:]
            hubTimedOut = response.timedOut ?? []
            if let installed = response.installed, !installed.isEmpty {
                hubInstalled.merge(installed) { _, new in new }
            }
            hubSearchMilliseconds = Int(Date().timeIntervalSince(started) * 1000)
        } catch {
            hubResults = []
            hubSourceCounts = [:]
            hubTimedOut = []
            hubSearchMilliseconds = Int(Date().timeIntervalSince(started) * 1000)
            if isUnsupported(error) {
                hubSupport = .unsupported
                hubUnsupportedNotice = "這個閘道版本不支援技能市集搜尋。"
            } else {
                hubErrorMessage = Self.describe(error)
            }
        }
    }

    /// Read a skill's SKILL.md and file manifest without installing it.
    func loadHubPreview(identifier: String) async {
        isLoadingPreview = true
        hubPreviewError = nil
        defer { isLoadingPreview = false }

        do {
            hubPreview = try await SkillHubREST.shared.preview(identifier: identifier)
            hubPreviewIdentifier = identifier
        } catch {
            hubPreview = nil
            hubPreviewIdentifier = nil
            hubPreviewError = Self.describe(error)
        }
    }

    /// Scan a skill for risky patterns without installing it.
    func runHubScan(identifier: String) async {
        isScanning = true
        hubScanError = nil
        defer { isScanning = false }

        do {
            hubScan = try await SkillHubREST.shared.scan(identifier: identifier)
            hubScanIdentifier = identifier
        } catch {
            hubScan = nil
            hubScanIdentifier = nil
            hubScanError = Self.describe(error)
        }
    }

    /// The optional skills that ship with Hermes but install on demand.
    func loadOfficialSkills() async {
        do {
            officialSkills = try await SkillHubREST.shared.official()
        } catch {
            officialSkills = []
        }
    }

    /// Install one hub skill.
    ///
    /// The hub install takes the identifier alone — not the published
    /// catalogue's sha and subdir — so the hub's own rows never travel
    /// through the catalogue's install path.
    func installHubSkill(identifier: String) async {
        busyHubIdentifiers.insert(identifier)
        defer { busyHubIdentifiers.remove(identifier) }

        do {
            guard let action = try await client.installSkillHub(identifier: identifier) else {
                hubErrorMessage = "gateway 沒有回應安裝工作。"
                return
            }
            await tail(action: action)
            notice = "已安裝技能"
            await refreshHubInstalled()
        } catch {
            hubErrorMessage = Self.describe(error)
        }
    }

    /// Whether the hub already holds this skill.
    ///
    /// A ClawHub install is keyed by "clawhub/<slug>" while the search hit
    /// carries the bare slug, so the lock file is asked under both.
    func isHubInstalled(_ result: SkillHubResult) -> Bool {
        if hubInstalled[result.identifier] != nil { return true }
        let installKey = SkillHubLogic.installIdentifier(
            source: result.source,
            identifier: result.identifier
        )
        return hubInstalled[installKey] != nil
    }

    /// The installed entry the hub knows for this hit.
    func hubInstalledEntry(_ result: SkillHubResult) -> SkillHubInstalledEntry? {
        if let entry = hubInstalled[result.identifier] { return entry }
        let installKey = SkillHubLogic.installIdentifier(
            source: result.source,
            identifier: result.identifier
        )
        return hubInstalled[installKey]
    }

    /// Re-read the installed list, so the badges answer for the new state.
    private func refreshHubInstalled() async {
        guard let response = try? await SkillHubREST.shared.sources() else { return }
        hubInstalled = response.installed ?? hubInstalled
    }

    /// Whether the failure means "this gateway has no hub" rather than
    /// "something went wrong".
    private func isUnsupported(_ error: Error) -> Bool {
        guard let hermesError = error as? HermesError else { return false }
        if case .server(let status, _) = hermesError {
            return status == 404 || status == 405
        }
        // The dashboard answers unknown routes with its own HTML, which is
        // not JSON — that is the same "no such route" answer.
        if case .decoding = hermesError { return true }
        return false
    }

    /// Watch a background action the gateway spawned for an install or an
    /// update, and report what it printed.
    private func tail(action: String) async {
        for _ in 0..<40 {
            guard let status = try? await client.connectorActionStatus(name: action) else { return }
            if status.running == false { return }
            try? await Task.sleep(for: .seconds(1.5))
        }
    }

    // MARK: - Helpers

    private static func describe(_ error: Error) -> String {
        if let hermesError = error as? HermesError {
            return hermesError.errorDescription ?? "未知錯誤"
        }
        if let urlError = error as? URLError {
            switch urlError.code {
            case .notConnectedToInternet:
                return "這個裝置目前沒有網路連線。"
            case .timedOut:
                return "下載目錄逾時，請再試一次。"
            default:
                return urlError.localizedDescription
            }
        }
        return error.localizedDescription
    }

    func clearError() {
        errorMessage = nil
    }

    func clearNotice() {
        notice = nil
    }
}
