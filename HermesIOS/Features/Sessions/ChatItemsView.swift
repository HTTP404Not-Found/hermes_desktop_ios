import Foundation
import Observation
import SwiftUI

// MARK: - Local model
//
// The desktop keeps a server-built index of everything a chat has produced and
// referenced. The phone has no such index yet, so these three small records
// are the phone's own model of it — filled from the transcript that is already
// loaded, never invented.

/// Something the agent produced and kept, with the versions it went through.
struct ChatArtifact: Identifiable, Hashable {
    let id: String
    let title: String
    let kind: String
    let versionCount: Int
    let updatedAt: Date
}

/// A file the conversation touched.
struct ChatFile: Identifiable, Hashable {
    let id: String
    let name: String
    let path: String
    let typeTag: String
    let updatedAt: Date
}

/// A page the conversation opened.
struct ChatLink: Identifiable, Hashable {
    let id: String
    let title: String
    let host: String
    let url: String
    let visitedAt: Date
}

// MARK: - Catalogue

/// The four sections of the chat-items pane, and the filter that sits above
/// them.
enum ChatItemsCatalog {

    enum Filter: String, CaseIterable, Identifiable {
        case all
        case routines
        case artifacts
        case files
        case web

        var id: String { rawValue }

        var title: String {
            switch self {
            case .all: return "全部"
            case .routines: return "例程"
            case .artifacts: return "素材"
            case .files: return "檔案"
            case .web: return "網頁"
            }
        }
    }

    enum Section: String, CaseIterable, Identifiable {
        case routines
        case artifacts
        case files
        case web

        var id: String { rawValue }

        var title: String {
            switch self {
            case .routines: return "例程"
            case .artifacts: return "素材"
            case .files: return "檔案"
            case .web: return "網頁"
            }
        }
    }

    /// How many rows a section shows before it offers to show the rest.
    static let collapsedRowCount = 3

    static func systemImage(forType tag: String) -> String {
        switch tag.uppercased() {
        case "PNG", "JPG", "JPEG", "GIF", "WEBP", "HEIC", "SVG": return "photo"
        case "PDF": return "doc.richtext"
        case "MP4", "MOV", "MKV", "AVI": return "film"
        case "MP3", "WAV", "M4A", "FLAC": return "waveform"
        case "ZIP", "TAR", "GZ": return "archivebox"
        case "SWIFT", "TS", "TSX", "JS", "JSX", "PY", "RS", "GO", "RB": return "chevron.left.forwardslash.chevron.right"
        default: return "doc"
        }
    }

    static func typeTag(for name: String) -> String {
        let ext = URL(fileURLWithPath: name).pathExtension
        return ext.isEmpty ? "檔案" : ext.uppercased()
    }

    static func title(forURL raw: String) -> String {
        guard let url = URL(string: raw) else { return raw }
        let last = url.lastPathComponent
        if !last.isEmpty, last != "/" { return last }
        return url.host ?? raw
    }

    static func host(forURL raw: String) -> String {
        URL(string: raw)?.host ?? raw
    }

    static func string(in arguments: [String: HermesValue], keys: [String]) -> String? {
        for key in keys {
            guard let value = arguments[key] else { continue }
            switch value {
            case .string(let text):
                if !text.isEmpty { return text }
            case .array(let items):
                if case .string(let text)? = items.first, !text.isEmpty { return text }
            default:
                break
            }
        }
        return nil
    }

    static func int(in arguments: [String: HermesValue], keys: [String]) -> Int? {
        for key in keys {
            guard let value = arguments[key] else { continue }
            switch value {
            case .number(let number): return Int(number)
            case .string(let text): return Int(text)
            default: break
            }
        }
        return nil
    }
}

// MARK: - Store

/// The chat-items screen's own state: which filter is on, which sections the
/// reader has expanded, and the items the transcript turned into.
@MainActor
@Observable
final class ChatItemsStore {

    var filter: ChatItemsCatalog.Filter = .all
    private(set) var artifacts: [ChatArtifact] = []
    private(set) var files: [ChatFile] = []
    private(set) var links: [ChatLink] = []
    private(set) var expandedSections: Set<ChatItemsCatalog.Section> = []

    // MARK: Building

    /// Rebuilds the item lists from the transcript that is already open.
    func rebuild(from turns: [HermesTurn]) {
        var artifacts: [ChatArtifact] = []
        var files: [ChatFile] = []
        var links: [ChatLink] = []
        var seenArtifacts: Set<String> = []
        var seenFiles: Set<String> = []
        var seenLinks: Set<String> = []

        for turn in turns {
            for call in turn.toolCalls {
                let arguments = call.arguments ?? [:]

                if let path = ChatItemsCatalog.string(
                    in: arguments,
                    keys: ["path", "file_path", "filePath", "filename", "file"]
                ) {
                    let name = URL(fileURLWithPath: path).lastPathComponent
                    if seenFiles.insert(path).inserted {
                        files.append(
                            ChatFile(
                                id: path,
                                name: name.isEmpty ? path : name,
                                path: path,
                                typeTag: ChatItemsCatalog.typeTag(for: name),
                                updatedAt: turn.createdAt
                            )
                        )
                    }
                }

                if let url = ChatItemsCatalog.string(
                    in: arguments,
                    keys: ["url", "href", "link", "address"]
                ) {
                    if seenLinks.insert(url).inserted {
                        links.append(
                            ChatLink(
                                id: url,
                                title: ChatItemsCatalog.title(forURL: url),
                                host: ChatItemsCatalog.host(forURL: url),
                                url: url,
                                visitedAt: turn.createdAt
                            )
                        )
                    }
                }

                if let artifact = ChatItemsCatalog.string(
                    in: arguments,
                    keys: ["artifact_id", "artifactId", "artifact", "artifact_path"]
                ) {
                    let kind = ChatItemsCatalog.string(
                        in: arguments,
                        keys: ["kind", "type", "artifact_kind", "format"]
                    ) ?? "素材"
                    let versions = ChatItemsCatalog.int(
                        in: arguments,
                        keys: ["version", "version_count", "versions"]
                    ) ?? 1
                    let title = ChatItemsCatalog.string(
                        in: arguments,
                        keys: ["title", "name", "label"]
                    ) ?? artifact
                    if seenArtifacts.insert(artifact).inserted {
                        artifacts.append(
                            ChatArtifact(
                                id: artifact,
                                title: title,
                                kind: kind,
                                versionCount: versions,
                                updatedAt: turn.createdAt
                            )
                        )
                    }
                }
            }
        }

        self.artifacts = artifacts
        self.files = files
        self.links = links
    }

    // MARK: Sections

    func toggle(_ section: ChatItemsCatalog.Section) {
        if expandedSections.contains(section) {
            expandedSections.remove(section)
        } else {
            expandedSections.insert(section)
        }
    }

    func isExpanded(_ section: ChatItemsCatalog.Section) -> Bool {
        expandedSections.contains(section)
    }

    func visibleCount(for section: ChatItemsCatalog.Section, total: Int) -> Int {
        expandedSections.contains(section) ? total : ChatItemsCatalog.collapsedRowCount
    }
}

// MARK: - View

/// Everything the focused chat has produced or referenced.
///
/// The desktop shows this as a right-hand panel beside the transcript. A phone
/// gives it a screen of its own: one filter at the top, four sections under
/// it, each with three rows and a link to the rest.
struct ChatItemsView: View {

    @Environment(HermesStore.self) private var store
    @Environment(AppSettings.self) private var settings

    @State private var local = ChatItemsStore()

    private var accent: Color { settings.accent.fill }

    var body: some View {
        ZStack {
            Palette.canvas.ignoresSafeArea()

            ScrollView {
                VStack(alignment: .leading, spacing: Metrics.space4) {
                    filterPicker
                    sourceBanner
                    sections
                }
                .padding(Metrics.space4)
            }
        }
        .navigationTitle("對話詳細內容")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear { local.rebuild(from: store.turns) }
        .onChange(of: store.turns.count) { _, _ in
            local.rebuild(from: store.turns)
        }
    }

    // MARK: - Chrome

    private var filterPicker: some View {
        Picker("", selection: Bindable(local).filter) {
            ForEach(ChatItemsCatalog.Filter.allCases) { option in
                Text(option.title).tag(option)
            }
        }
        .pickerStyle(.segmented)
        .labelsHidden()
    }

    private var sourceBanner: some View {
        InlineBanner(
            kind: .info,
            title: "只涵蓋目前這場對話",
            message: "素材、檔案與網頁是從這場對話的工具呼叫整理而來；Hermes 尚未在 iOS 端提供跨對話的完整索引。"
        )
    }

    // MARK: - Sections

    @ViewBuilder
    private var sections: some View {
        if local.filter == .all || local.filter == .routines {
            routinesSection
        }
        if local.filter == .all || local.filter == .artifacts {
            artifactsSection
        }
        if local.filter == .all || local.filter == .files {
            filesSection
        }
        if local.filter == .all || local.filter == .web {
            webSection
        }

        if !hasAnything {
            EmptyStateView(
                systemImage: "tray",
                title: "還沒有任何項目",
                message: "這場對話還沒有產出素材、碰過檔案或開過網頁。對話進行時產生的內容會出現在這裡。"
            )
            .padding(.top, Metrics.space4)
        }
    }

    private var routinesSection: some View {
        let jobs = store.cronJobs
        return VStack(alignment: .leading, spacing: Metrics.space2) {
            SectionHeader("例程", subtitle: "\(jobs.count) 項")
            if jobs.isEmpty {
                emptyLine("這個代理還沒有排程工作。")
            } else {
                ForEach(jobs.prefix(local.visibleCount(for: .routines, total: jobs.count))) { job in
                    routineRow(job)
                }
                if jobs.count > ChatItemsCatalog.collapsedRowCount {
                    seeAllButton(.routines)
                }
            }
        }
    }

    private var artifactsSection: some View {
        VStack(alignment: .leading, spacing: Metrics.space2) {
            SectionHeader("素材", subtitle: "\(local.artifacts.count) 項")
            if local.artifacts.isEmpty {
                emptyLine("這場對話還沒有產出素材。")
            } else {
                ForEach(local.artifacts.prefix(local.visibleCount(for: .artifacts, total: local.artifacts.count))) { artifact in
                    artifactRow(artifact)
                }
                if local.artifacts.count > ChatItemsCatalog.collapsedRowCount {
                    seeAllButton(.artifacts)
                }
            }
        }
    }

    private var filesSection: some View {
        VStack(alignment: .leading, spacing: Metrics.space2) {
            SectionHeader("檔案", subtitle: "\(local.files.count) 項")
            if local.files.isEmpty {
                emptyLine("這場對話還沒有讀寫過檔案。")
            } else {
                ForEach(local.files.prefix(local.visibleCount(for: .files, total: local.files.count))) { file in
                    fileRow(file)
                }
                if local.files.count > ChatItemsCatalog.collapsedRowCount {
                    seeAllButton(.files)
                }
            }
        }
    }

    private var webSection: some View {
        VStack(alignment: .leading, spacing: Metrics.space2) {
            SectionHeader("網頁", subtitle: "\(local.links.count) 項")
            if local.links.isEmpty {
                emptyLine("這場對話還沒有開過網頁。")
            } else {
                ForEach(local.links.prefix(local.visibleCount(for: .web, total: local.links.count))) { link in
                    linkRow(link)
                }
                if local.links.count > ChatItemsCatalog.collapsedRowCount {
                    seeAllButton(.web)
                }
            }
        }
    }

    private var hasAnything: Bool {
        !store.cronJobs.isEmpty
            || !local.artifacts.isEmpty
            || !local.files.isEmpty
            || !local.links.isEmpty
    }

    // MARK: - Rows

    private func routineRow(_ job: CronJob) -> some View {
        HStack(spacing: 10) {
            IconTile(systemImage: "clock.arrow.circlepath", colors: [accent, accent.opacity(0.6)], size: 30)
            VStack(alignment: .leading, spacing: 2) {
                Text(job.displayName)
                    .font(Typo.body.weight(.medium))
                    .foregroundStyle(Palette.textPrimary)
                    .lineLimit(1)
                Text(job.displaySchedule)
                    .font(Typo.meta)
                    .foregroundStyle(Palette.textTertiary)
                    .lineLimit(1)
            }
            Spacer(minLength: 6)
            StatusDot(color: jobTint(job))
                .accessibilityLabel(jobStatusLabel(job))
        }
        .padding(.vertical, 6)
        .contentShape(Rectangle())
    }

    private func artifactRow(_ artifact: ChatArtifact) -> some View {
        HStack(spacing: 10) {
            IconTile(systemImage: "square.stack.3d.up", colors: [Primitive.violet, Primitive.pink], size: 30)
            VStack(alignment: .leading, spacing: 2) {
                Text(artifact.title)
                    .font(Typo.body.weight(.medium))
                    .foregroundStyle(Palette.textPrimary)
                    .lineLimit(1)
                Text("\(artifact.kind) · \(artifact.versionCount) 個版本")
                    .font(Typo.meta)
                    .foregroundStyle(Palette.textTertiary)
                    .lineLimit(1)
            }
            Spacer(minLength: 6)
            Text(SessionClock.age(for: artifact.updatedAt))
                .font(Typo.micro)
                .foregroundStyle(Palette.textTertiary)
        }
        .padding(.vertical, 6)
        .contentShape(Rectangle())
    }

    private func fileRow(_ file: ChatFile) -> some View {
        HStack(spacing: 10) {
            IconTile(
                systemImage: ChatItemsCatalog.systemImage(forType: file.typeTag),
                colors: [Primitive.cyan, Primitive.blue],
                size: 30
            )
            VStack(alignment: .leading, spacing: 4) {
                Text(file.name)
                    .font(Typo.body.weight(.medium))
                    .foregroundStyle(Palette.textPrimary)
                    .lineLimit(1)
                HStack(spacing: 6) {
                    TagPill(text: file.typeTag, tint: Palette.textSecondary)
                    Text(SessionClock.age(for: file.updatedAt))
                        .font(Typo.micro)
                        .foregroundStyle(Palette.textTertiary)
                }
            }
            Spacer(minLength: 0)
        }
        .padding(.vertical, 6)
        .contentShape(Rectangle())
    }

    private func linkRow(_ link: ChatLink) -> some View {
        HStack(spacing: 10) {
            IconTile(systemImage: "link", colors: [Primitive.green, Primitive.cyan], size: 30)
            VStack(alignment: .leading, spacing: 2) {
                Text(link.title)
                    .font(Typo.body.weight(.medium))
                    .foregroundStyle(Palette.textPrimary)
                    .lineLimit(1)
                Text(link.host)
                    .font(Typo.meta)
                    .foregroundStyle(Palette.textTertiary)
                    .lineLimit(1)
            }
            Spacer(minLength: 6)
            Text(SessionClock.age(for: link.visitedAt))
                .font(Typo.micro)
                .foregroundStyle(Palette.textTertiary)
        }
        .padding(.vertical, 6)
        .contentShape(Rectangle())
    }

    private func emptyLine(_ text: String) -> some View {
        Text(text)
            .font(Typo.meta)
            .foregroundStyle(Palette.textTertiary)
            .padding(.vertical, Metrics.space2)
    }

    private func seeAllButton(_ section: ChatItemsCatalog.Section) -> some View {
        Button {
            local.toggle(section)
        } label: {
            HStack(spacing: 4) {
                Text(local.isExpanded(section) ? "顯示較少" : "查看全部")
                Image(systemName: local.isExpanded(section) ? "chevron.up" : "chevron.right")
                    .font(.system(size: 10, weight: .bold))
            }
            .font(Typo.ui)
            .foregroundStyle(accent)
        }
        .buttonStyle(.plain)
    }

    private func jobTint(_ job: CronJob) -> Color {
        if (job.failureStreak ?? 0) > 0 { return Palette.danger }
        if job.enabled == false { return Palette.textQuaternary }
        return Palette.live
    }

    private func jobStatusLabel(_ job: CronJob) -> String {
        if (job.failureStreak ?? 0) > 0 { return "需要關注" }
        if job.enabled == false { return "已停用" }
        return "已排程"
    }
}
