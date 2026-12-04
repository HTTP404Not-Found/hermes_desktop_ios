import SwiftUI

// The five tab shells. Each one owns the top-level navigation for its area;
// the area's screens live in the feature folder that owns them.

struct ChatTabView: View {
    var body: some View { ChatHomeView() }
}

struct SessionsTabView: View {
    var body: some View {
        NavigationStack {
            SessionsListView()
        }
    }
}

/// The workspace tab: the project tree, the review pane, the terminal
/// transcript and the artifact library are four views of the same machine, so
/// they share one navigation stack under a segmented control.
struct FilesTabView: View {
    enum Section: String, CaseIterable, Identifiable {
        case project, review, terminal, library

        var id: String { rawValue }

        var title: String {
            switch self {
            case .project: return "專案"
            case .review: return "變更"
            case .terminal: return "終端"
            case .library: return "素材"
            }
        }
    }

    @State private var section: Section = .project

    var body: some View {
        NavigationStack {
            Group {
                switch section {
                case .project: FilesBrowserView()
                case .review: ReviewChangesView()
                case .terminal: TerminalOutputView()
                case .library: LibraryView()
                }
            }
            .safeAreaInset(edge: .top, spacing: 0) {
                Picker("工作區", selection: $section) {
                    ForEach(Section.allCases) { item in
                        Text(item.title).tag(item)
                    }
                }
                .pickerStyle(.segmented)
                .padding(.horizontal, Metrics.gutter)
                .padding(.vertical, Metrics.space2)
                .background(Palette.stage)
            }
        }
    }
}

struct SettingsTabView: View {
    var body: some View {
        NavigationStack {
            SettingsHomeView()
        }
    }
}

/// The capabilities hub. One row per area, each pushing that area's list.
struct CapabilitiesTabView: View {
    @Environment(HermesStore.self) private var store

    var body: some View {
        NavigationStack {
            List {
                Section {
                    NavigationLink {
                        SkillsListView()
                    } label: {
                        HubRow(
                            systemImage: "wand.and.stars",
                            title: "技能",
                            subtitle: "代理可以使用的專業能力",
                            count: store.skills.count,
                            tint: Primitive.blue
                        )
                    }
                    NavigationLink {
                        CatalogView()
                    } label: {
                        HubRow(
                            systemImage: "storefront.fill",
                            title: "技能市集",
                            subtitle: "瀏覽並安裝可用的技能",
                            count: nil,
                            tint: Primitive.blueInkDark
                        )
                    }
                    NavigationLink {
                        ToolsetsListView()
                    } label: {
                        HubRow(
                            systemImage: "wrench.and.screwdriver.fill",
                            title: "工具集",
                            subtitle: "工具的組合與啟用狀態",
                            count: store.toolsets.count,
                            tint: Primitive.violet
                        )
                    }
                    NavigationLink {
                        MCPServersView()
                    } label: {
                        HubRow(
                            systemImage: "cube.transparent",
                            title: "MCP 伺服器",
                            subtitle: "外部工具伺服器",
                            count: store.mcpServers.count,
                            tint: Primitive.cyan
                        )
                    }
                    NavigationLink {
                        ConnectorsView()
                    } label: {
                        HubRow(
                            systemImage: "app.connected.to.app.below.fill",
                            title: "連接器",
                            subtitle: "已連結的應用程式與帳號",
                            count: nil,
                            tint: Primitive.greenDeep
                        )
                    }
                    NavigationLink {
                        PluginsView()
                    } label: {
                        HubRow(
                            systemImage: "puzzlepiece.extension.fill",
                            title: "外掛",
                            subtitle: "擴充 Hermes 的套件",
                            count: nil,
                            tint: Primitive.orangeDeep
                        )
                    }
                    NavigationLink {
                        AgentsListView()
                    } label: {
                        HubRow(
                            systemImage: "person.2.fill",
                            title: "代理",
                            subtitle: "Hermes 設定檔與人格",
                            count: store.profiles.count,
                            tint: Primitive.greenDeep
                        )
                    }
                } header: {
                    Text("能力")
                }

                Section {
                    NavigationLink {
                        RoutinesListView()
                    } label: {
                        HubRow(
                            systemImage: "clock.arrow.circlepath",
                            title: "例程",
                            subtitle: "排程與自動執行的工作",
                            count: store.cronJobs.count,
                            tint: Primitive.orangeDeep
                        )
                    }
                    NavigationLink {
                        MessagingPlatformsView()
                    } label: {
                        HubRow(
                            systemImage: "message.fill",
                            title: "訊息平台",
                            subtitle: "Telegram、Discord 等",
                            count: store.messagingPlatforms.count,
                            tint: Primitive.pink
                        )
                    }
                    NavigationLink {
                        WebhooksView()
                    } label: {
                        HubRow(
                            systemImage: "arrow.triangle.branch",
                            title: "Webhooks",
                            subtitle: "外部事件觸發代理",
                            count: store.webhooks?.subscriptions?.count ?? 0,
                            tint: Primitive.red
                        )
                    }
                    NavigationLink {
                        InboxView()
                    } label: {
                        HubRow(
                            systemImage: "tray.fill",
                            title: "收件匣",
                            subtitle: "等待你處理的事項",
                            count: nil,
                            tint: Primitive.yellow
                        )
                    }
                } header: {
                    Text("自動化")
                }

                Section {
                    NavigationLink {
                        StarmapView()
                    } label: {
                        HubRow(
                            systemImage: "point.3.connected.trianglepath.dotted",
                            title: "記憶圖譜",
                            subtitle: "代理學到的東西",
                            count: nil,
                            tint: Primitive.blueInkDark
                        )
                    }
                    NavigationLink {
                        CommandCenterView()
                    } label: {
                        HubRow(
                            systemImage: "bolt.fill",
                            title: "指令中心",
                            subtitle: "一次做完所有事",
                            count: nil,
                            tint: Primitive.blue
                        )
                    }
                } header: {
                    Text("更多")
                }
            }
            .navigationTitle("能力")
        }
    }
}

private struct HubRow: View {
    var systemImage: String
    var title: String
    var subtitle: String
    var count: Int?
    var tint: Color

    var body: some View {
        HStack(spacing: 12) {
            IconTile(systemImage: systemImage, colors: [tint, tint.opacity(0.6)], size: 34)
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(Typo.body)
                    .foregroundStyle(Palette.textPrimary)
                Text(subtitle)
                    .font(Typo.meta)
                    .foregroundStyle(Palette.textTertiary)
            }
            Spacer(minLength: 0)
            if let count, count > 0 {
                Text("\(count)")
                    .font(Typo.chip)
                    .foregroundStyle(Palette.textSecondary)
                    .padding(.horizontal, 7)
                    .padding(.vertical, 3)
                    .background {
                        Capsule().fill(Palette.fill8)
                    }
            }
        }
        .padding(.vertical, 4)
    }
}
