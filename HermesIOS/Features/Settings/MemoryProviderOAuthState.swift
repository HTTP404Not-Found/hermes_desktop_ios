import Foundation
import SwiftUI

/// A memory provider's OAuth connect.
///
/// Ported from the desktop's memory connect sheet
/// (apps/desktop/src/app/settings/memory/connect.tsx): the status endpoint
/// says whether the provider has an OAuth flow at all, the start endpoint
/// begins it, and the status endpoint is polled until it settles.
@MainActor
@Observable
final class MemoryProviderOAuthState {
    /// Where the connect stands. `nil` until the provider has been asked.
    private(set) var status: MemoryProviderOAuthStatus?
    /// Whether the provider has an OAuth flow.
    ///
    /// A provider without one answers 404, and the desktop then hides the
    /// whole connect block rather than offering a button that cannot work.
    private(set) var isCapable = false
    /// The connect is running.
    private(set) var isPending = false
    /// Why it failed, or what it is waiting for.
    private(set) var detail: String?

    @ObservationIgnored private let client = HermesClient()
    @ObservationIgnored private var configured = false
    @ObservationIgnored private var pollTask: Task<Void, Never>?
    /// The app settings, so the client can be pointed at the gateway.
    @ObservationIgnored private var appSettings: AppSettings?

    /// How often the status is asked while a connect is running.
    private static let pollInterval: Duration = .milliseconds(1500)
    /// How long a connect may take before it is called a timeout.
    private static let pollTimeout: Duration = .seconds(120)

    func configure(with settings: AppSettings) async {
        appSettings = settings
        guard !configured else { return }
        configured = true
        await client.configure(baseURL: settings.normalizedServerURL, apiKey: settings.apiKey)
    }

    /// Ask whether this provider has an OAuth flow, and where it stands.
    func load(provider: String, settings: AppSettings) async {
        await configure(with: settings)
        do {
            let status = try await client.memoryProviderOAuthStatus(provider: provider)
            self.status = status
            isCapable = true
            detail = status.detail
        } catch {
            // 404 means the provider has no OAuth flow: the connect block is
            // hidden rather than offering a button that cannot work.
            isCapable = false
            status = nil
        }
    }

    /// Begin the connect and watch it until it settles.
    func connect(_ provider: String) async {
        guard !isPending else { return }
        isPending = true
        detail = nil
        do {
            try await client.startMemoryProviderOAuth(provider: provider)
        } catch {
            detail = "連線沒有開始。"
            isPending = false
            return
        }

        pollTask?.cancel()
        pollTask = Task { [weak self] in
            let deadline = Date().addingTimeInterval(120)
            while !Task.isCancelled {
                try? await Task.sleep(for: MemoryProviderOAuthState.pollInterval)
                guard !Task.isCancelled else { return }
                await self?.poll(provider: provider, deadline: deadline)
                if self?.isPending == false { return }
            }
        }
    }

    private func poll(provider: String, deadline: Date) async {
        do {
            let next = try await client.memoryProviderOAuthStatus(provider: provider)
            status = next
            if next.state == "pending" {
                if Date() > deadline {
                    detail = "連線逾時，請再試一次。"
                    isPending = false
                }
                return
            }
            isPending = false
            detail = next.detail
            if next.state == "error" {
                detail = next.detail ?? "連線失敗。"
            }
        } catch {
            // A transient failure keeps the poll going until the deadline.
        }
    }

    /// The connect state in words.
    func label(for status: MemoryProviderOAuthStatus) -> String {
        switch status.state {
        case "connected": return "已連線"
        case "pending": return "等待中"
        case "error": return "連線失敗"
        default: return status.connected == true ? "已連線" : "未連線"
        }
    }

}
