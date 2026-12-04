import Observation
import SwiftUI

/// Navigation state shared across the app.
@MainActor
@Observable
final class AppRouter {
    enum Tab: String, Hashable, CaseIterable, Identifiable {
        case chat, sessions, files, skills, settings

        var id: String { rawValue }

        var title: String {
            switch self {
            case .chat: return "對話"
            case .sessions: return "記錄"
            case .files: return "檔案"
            case .skills: return "能力"
            case .settings: return "設定"
            }
        }

        var systemImage: String {
            switch self {
            case .chat: return "bubble.left.and.bubble.right.fill"
            case .sessions: return "clock.arrow.circlepath"
            case .files: return "folder.fill"
            case .skills: return "sparkles"
            case .settings: return "gearshape.fill"
            }
        }
    }

    var selectedTab: Tab = .chat
    var isSidebarPresented = false

    /// Deep-link target used when the app is opened via the `hermes://` scheme.
    var pendingDeepLink: URL?

    /// Route a `hermes://` URL. `hermes://tab/<name>` selects a tab; anything
    /// else is kept for the screen that knows how to open it.
    func open(_ url: URL) {
        pendingDeepLink = url
        guard url.scheme?.lowercased() == "hermes" else { return }
        let first = url.pathComponents.first { $0 != "/" }?.lowercased()
        guard url.host?.lowercased() == "tab", let first, let tab = Tab(rawValue: first) else { return }
        selectedTab = tab
    }
}
