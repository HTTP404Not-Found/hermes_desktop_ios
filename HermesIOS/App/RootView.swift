import SwiftUI

struct RootView: View {
    @Environment(AppSettings.self) private var settings
    @Environment(HermesStore.self) private var store
    @Environment(AppRouter.self) private var router
    // The scene's lifecycle. The phone has no live state that spans
    // conversations, so the background-finished unread mark is decided at
    // the foreground boundary (C9).
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        // The glow is a background, not a ZStack sibling: the artwork's circles
        // are larger than any phone, and as siblings they would widen the root
        // container so every screen behind them is laid out wider than the
        // display and clipped on both edges. A background is proposed the
        // content's size and can never expand it.
        content
            .background {
                if settings.ambientCanvasEnabled {
                    AmbientCanvas(accent: settings.accent.fill)
                } else {
                    Palette.canvas.ignoresSafeArea()
                }
            }
            .overlay(alignment: .top) { errorBanner }
            .task {
                // Unstructured on purpose: connecting swaps this view's content
                // from the connect screen to the tabs, and a view-owned task
                // would be cancelled mid-load, leaving every tab empty while the
                // status probe had already succeeded.
                Task { await store.configure(with: settings) }
            }
            .onChange(of: settings.serverURL) { _, _ in
                Task { await store.configure(with: settings) }
            }
            // The background-finished unread mark (C9). The desktop lights
            // the row on its live busy→idle edge
            // (apps/desktop/src/store/session-states.ts:806-830); a phone
            // has no cross-conversation live state, so the edge is read at
            // the foreground boundary: which conversations were running
            // when the app left, and which of them are idle now.
            .onChange(of: scenePhase) { _, phase in
                switch phase {
                case .background:
                    SessionFinishedUnreadStore.shared.noteRunning(sessions: listedSessions)
                case .active:
                    Task {
                        // Nothing to read while the app has no server.
                        guard case .connected = store.connection else { return }
                        await store.loadSessions()
                        SessionFinishedUnreadStore.shared.reconcile(
                            sessions: listedSessions,
                            currentSessionID: store.currentSessionID
                        )
                    }
                default:
                    break
                }
            }
    }

    /// The conversations on screen right now: the live list, or the
    /// cross-profile list when that is the scope in effect.
    private var listedSessions: [SessionInfo] {
        store.sessionScope == .active ? store.sessions : store.scopedSessions
    }

    @ViewBuilder
    private var content: some View {
        switch store.connection {
        case .unconfigured:
            ConnectView()
                .transition(.opacity.combined(with: .scale(scale: 0.98)))
        case .connecting:
            ProgressView("正在連線 Hermes 伺服器…")
                .font(Typo.callout)
                .foregroundStyle(Palette.textSecondary)
                .controlSize(.large)
        case .needsSignIn:
            ConnectView()
                .transition(.opacity)
        case .connected, .failed:
            MainTabView()
                .transition(.opacity)
        }
    }

    @ViewBuilder
    private var errorBanner: some View {
        if let error = store.lastError {
            InlineBanner(kind: .error, title: "發生錯誤", message: error)
                .padding(.horizontal, Metrics.gutter)
                .padding(.top, 4)
                .transition(.move(edge: .top).combined(with: .opacity))
                .task(id: error) {
                    try? await Task.sleep(for: .seconds(5))
                    store.clearError()
                }
        }
    }
}

// MARK: - Tab shell

struct MainTabView: View {
    @Environment(AppRouter.self) private var router

    var body: some View {
        TabView(selection: Bindable(router).selectedTab) {
            ChatTabView()
                .tabItem { Label(AppRouter.Tab.chat.title, systemImage: AppRouter.Tab.chat.systemImage) }
                .tag(AppRouter.Tab.chat)

            SessionsTabView()
                .tabItem { Label(AppRouter.Tab.sessions.title, systemImage: AppRouter.Tab.sessions.systemImage) }
                .tag(AppRouter.Tab.sessions)

            FilesTabView()
                .tabItem { Label(AppRouter.Tab.files.title, systemImage: AppRouter.Tab.files.systemImage) }
                .tag(AppRouter.Tab.files)

            CapabilitiesTabView()
                .tabItem { Label(AppRouter.Tab.skills.title, systemImage: AppRouter.Tab.skills.systemImage) }
                .tag(AppRouter.Tab.skills)

            SettingsTabView()
                .tabItem { Label(AppRouter.Tab.settings.title, systemImage: AppRouter.Tab.settings.systemImage) }
                .tag(AppRouter.Tab.settings)
        }
        .tint(router.selectedTab.tint)
    }
}

extension AppRouter.Tab {
    var tint: Color {
        switch self {
        case .chat: return Primitive.blue
        case .sessions: return Primitive.violet
        case .files: return Primitive.cyan
        case .skills: return Primitive.greenDeep
        case .settings: return Palette.textSecondary
        }
    }
}
