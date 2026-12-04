import SwiftUI
import UIKit

/// Everything recent sessions produced or referenced: artifacts, files and links.
///
/// The desktop builds this index in the renderer by reading the transcripts of
/// the most recent sessions — the gateway has no artifact endpoint. The phone
/// does the same, capped at a handful of sessions so a refresh stays cheap, and
/// says how many it skipped when a transcript could not be read.
struct LibraryView: View {
    @Environment(HermesStore.self) private var store
    @Environment(AppSettings.self) private var settings
    @Environment(\.openURL) private var openURL

    @State private var library = LibraryStore()
    @State private var query = ""
    @State private var filter: LibraryEntry.Kind? = nil
    @State private var previewNode: ProjectFileNode?
    @State private var selectedEntry: LibraryEntry?

    private var accent: Color { settings.accent.fill }

    private var entries: [LibraryEntry] {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return library.entries.filter { entry in
            if let filter, entry.kind != filter { return false }
            guard !trimmed.isEmpty else { return true }
            return entry.title.lowercased().contains(trimmed)
                || entry.detail.lowercased().contains(trimmed)
                || entry.sessionTitle.lowercased().contains(trimmed)
        }
    }

    var body: some View {
        content
            .navigationTitle("素材")
            .navigationBarTitleDisplayMode(.inline)
            .searchable(text: $query, prompt: "搜尋素材")
            .toolbar { toolbarContent }
            .task { await library.load(settings: settings, sessions: store.sessions) }
            .refreshable { await library.load(settings: settings, sessions: store.sessions) }
            .sheet(item: $previewNode) { node in
                NavigationStack {
                    FilePreviewScreen(node: node)
                }
            }
            .sheet(item: $selectedEntry) { entry in
                NavigationStack {
                    LibraryEntryScreen(entry: entry)
                }
            }
    }

    // MARK: - Content

    @ViewBuilder
    private var content: some View {
        if library.isLoading && library.entries.isEmpty {
            ProgressView("正在整理最近的對話…")
                .font(Typo.callout)
                .foregroundStyle(Palette.textSecondary)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if library.entries.isEmpty {
            if let error = library.errorMessage {
                EmptyStateView(
                    systemImage: "exclamationmark.triangle",
                    title: "無法整理素材",
                    message: error,
                    actionTitle: "重新整理"
                ) {
                    Task { await library.load(settings: settings, sessions: store.sessions) }
                }
            } else {
                EmptyStateView(
                    systemImage: "photo.stack",
                    title: "還沒有素材",
                    message: "代理產生檔案、網頁或連結後，會出現在這裡。"
                )
            }
        } else {
            list
        }
    }

    private var list: some View {
        List {
            if let notice = library.notice {
                Section {
                    InlineBanner(kind: .info, title: "只掃描了部分對話", message: notice)
                        .listRowInsets(EdgeInsets(top: 8, leading: Metrics.gutter, bottom: 8, trailing: Metrics.gutter))
                }
            }

            Section {
                filterBar
                    .listRowInsets(EdgeInsets(top: 4, leading: Metrics.gutter, bottom: 4, trailing: Metrics.gutter))
                    .listRowBackground(Color.clear)
            }

            ForEach(grouped, id: \.sessionID) { group in
                Section(group.title) {
                    ForEach(group.entries) { entry in
                        Button {
                            open(entry)
                        } label: {
                            LibraryRow(entry: entry)
                        }
                        .buttonStyle(.plain)
                        .contextMenu {
                            Button {
                                UIPasteboard.general.string = entry.path ?? entry.url ?? entry.title
                            } label: {
                                Label("複製", systemImage: "doc.on.doc")
                            }
                        }
                    }
                }
            }
        }
        .listStyle(.insetGrouped)
    }

    private var grouped: [(sessionID: String, title: String, entries: [LibraryEntry])] {
        Dictionary(grouping: entries, by: { $0.sessionID })
            .map { (sessionID: $0.key, title: $0.value.first?.sessionTitle ?? "對話", entries: $0.value) }
            .sorted { ($0.entries.first?.updatedAt ?? .distantPast) > ($1.entries.first?.updatedAt ?? .distantPast) }
    }

    private var filterBar: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: Metrics.space2) {
                FilterChip(title: "全部", isSelected: filter == nil, accent: accent) { filter = nil }
                ForEach(LibraryEntry.Kind.allCases) { kind in
                    FilterChip(title: kind.title, isSelected: filter == kind, accent: accent) { filter = kind }
                }
            }
            .padding(.vertical, 2)
        }
    }

    @ToolbarContentBuilder
    private var toolbarContent: some ToolbarContent {
        ToolbarItem(placement: .topBarTrailing) {
            Button {
                Task { await library.load(settings: settings, sessions: store.sessions) }
            } label: {
                Image(systemName: "arrow.clockwise")
            }
            .accessibilityLabel("重新整理")
        }
    }

    // MARK: - Opening

    private func open(_ entry: LibraryEntry) {
        switch entry.kind {
        case .file:
            previewNode = ProjectFileNode(name: entry.title, path: entry.path ?? entry.title, isDirectory: false)
        case .artifact:
            // An artifact whose id is a workspace path can be read like a file;
            // anything else is metadata only.
            if let path = entry.path, path.contains("/") {
                previewNode = ProjectFileNode(name: entry.title, path: path, isDirectory: false)
            } else {
                selectedEntry = entry
            }
        case .link:
            if let raw = entry.url, let url = URL(string: raw) {
                openURL(url)
            } else {
                selectedEntry = entry
            }
        }
    }
}

// MARK: - Entry

/// One thing a session produced, with the session it came from.
struct LibraryEntry: Identifiable, Hashable {
    enum Kind: String, CaseIterable, Identifiable {
        case artifact, file, link

        var id: String { rawValue }

        var title: String {
            switch self {
            case .artifact: return "素材"
            case .file: return "檔案"
            case .link: return "網頁"
            }
        }

        var systemImage: String {
            switch self {
            case .artifact: return "shippingbox"
            case .file: return "doc"
            case .link: return "link"
            }
        }
    }

    var id: String
    var kind: Kind
    var title: String
    var detail: String
    var path: String?
    var url: String?
    var sessionID: String
    var sessionTitle: String
    var updatedAt: Date
}

private struct LibraryRow: View {
    let entry: LibraryEntry

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: entry.kind == .file
                  ? ChatItemsCatalog.systemImage(forType: entry.detail)
                  : entry.kind.systemImage)
                .font(.system(size: 14))
                .foregroundStyle(Palette.textSecondary)
                .frame(width: 22)
            VStack(alignment: .leading, spacing: 2) {
                Text(entry.title)
                    .font(Typo.body)
                    .foregroundStyle(Palette.textPrimary)
                    .lineLimit(1)
                Text(entry.detail)
                    .font(Typo.meta)
                    .foregroundStyle(Palette.textTertiary)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
            Spacer(minLength: 6)
            Text(entry.updatedAt, style: .relative)
                .font(Typo.micro)
                .foregroundStyle(Palette.textTertiary)
        }
        .padding(.vertical, 3)
        .contentShape(Rectangle())
    }
}

private struct LibraryEntryScreen: View {
    let entry: LibraryEntry

    @Environment(\.dismiss) private var dismiss

    var body: some View {
        List {
            Section {
                KeyValueRow(key: "名稱", value: entry.title)
                KeyValueRow(key: "類型", value: entry.detail)
                KeyValueRow(key: "來源對話", value: entry.sessionTitle)
                if let path = entry.path {
                    KeyValueRow(key: "路徑", value: path, mono: true)
                }
            }
            Section {
                Text("這個素材沒有可開啟的內容：閘道器只回報它的名稱與類型，沒有提供本體。")
                    .font(Typo.callout)
                    .foregroundStyle(Palette.textSecondary)
            }
        }
        .navigationTitle("素材資訊")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button("完成") { dismiss() }
            }
        }
    }
}

// MARK: - Store

/// Builds the library from the transcripts of the most recent sessions.
@MainActor
@Observable
final class LibraryStore {

    private(set) var entries: [LibraryEntry] = []
    private(set) var isLoading = false
    private(set) var errorMessage: String?
    /// Set when some sessions could not be read, with the count.
    private(set) var notice: String?

    @ObservationIgnored private let client = HermesClient()
    @ObservationIgnored private let index = ChatItemsStore()
    @ObservationIgnored private var configuredBaseURL: URL?
    @ObservationIgnored private var configuredAPIKey: String?

    /// How many sessions one scan reads. The desktop reads thirty; a phone pays
    /// for every transcript it pulls, so the cap is lower and the count is
    /// visible in the list.
    static let sessionLimit = 8
    static let entryLimit = 200

    func load(settings: AppSettings, sessions: [SessionInfo]) async {
        isLoading = true
        errorMessage = nil
        notice = nil
        defer { isLoading = false }

        await configure(settings)

        let recent = sessions
            .filter { !($0.archived ?? false) }
            .sorted { ($0.lastActive ?? .distantPast) > ($1.lastActive ?? .distantPast) }
            .prefix(Self.sessionLimit)

        guard !recent.isEmpty else {
            entries = []
            return
        }

        var collected: [LibraryEntry] = []
        var skipped = 0
        var firstError: String?

        for session in recent {
            do {
                let response = try await client.sessionMessages(id: session.id, limit: 200)
                let turns = (response.messages ?? []).map(HermesTurn.init(message:))
                index.rebuild(from: turns)
                collected.append(contentsOf: Self.entries(from: index, session: session))
            } catch {
                skipped += 1
                if firstError == nil { firstError = Self.describe(error) }
            }
            if collected.count >= Self.entryLimit { break }
        }

        entries = Array(collected.prefix(Self.entryLimit))
        if entries.isEmpty, let firstError {
            errorMessage = firstError
        }
        if skipped > 0 {
            notice = "有 \(skipped) 場對話的記錄讀取失敗，已略過。"
        }
    }

    private static func entries(from index: ChatItemsStore, session: SessionInfo) -> [LibraryEntry] {
        var output: [LibraryEntry] = []
        for artifact in index.artifacts {
            output.append(LibraryEntry(
                id: "\(session.id):artifact:\(artifact.id)",
                kind: .artifact,
                title: artifact.title,
                detail: artifact.kind,
                path: artifact.id.contains("/") ? artifact.id : nil,
                url: nil,
                sessionID: session.id,
                sessionTitle: session.displayTitle,
                updatedAt: artifact.updatedAt
            ))
        }
        for file in index.files {
            output.append(LibraryEntry(
                id: "\(session.id):file:\(file.id)",
                kind: .file,
                title: file.name,
                detail: file.typeTag,
                path: file.path,
                url: nil,
                sessionID: session.id,
                sessionTitle: session.displayTitle,
                updatedAt: file.updatedAt
            ))
        }
        for link in index.links {
            output.append(LibraryEntry(
                id: "\(session.id):link:\(link.id)",
                kind: .link,
                title: link.title,
                detail: link.host,
                path: nil,
                url: link.url,
                sessionID: session.id,
                sessionTitle: session.displayTitle,
                updatedAt: link.visitedAt
            ))
        }
        return output
    }

    private func configure(_ settings: AppSettings) async {
        let baseURL = settings.normalizedServerURL
        let apiKey = settings.apiKey
        guard configuredBaseURL != baseURL || configuredAPIKey != apiKey else { return }
        configuredBaseURL = baseURL
        configuredAPIKey = apiKey
        await client.configure(baseURL: baseURL, apiKey: apiKey)
    }

    private static func describe(_ error: Error) -> String {
        if let hermesError = error as? HermesError {
            return hermesError.errorDescription ?? "未知錯誤"
        }
        return error.localizedDescription
    }
}
