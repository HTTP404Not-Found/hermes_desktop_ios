import Foundation
import Observation

/// The agent's terminal output, read-only.
///
/// A phone cannot host a PTY, so the screen shows what the agent's shell
/// commands printed: the command line, the two streams, the exit code and
/// how long it took. Nothing here writes into a remote shell.
@MainActor
@Observable
final class TerminalOutputStore {

    private(set) var runs: [TerminalRun] = []
    /// The run the detail sheet shows.
    var selectedRunID: String?

    /// Rebuild the list from the transcript.
    func sync(with turns: [HermesTurn]) {
        runs = TerminalRunBuilder.runs(from: turns)
        if let selectedRunID, !runs.contains(where: { $0.id == selectedRunID }) {
            self.selectedRunID = nil
        }
    }

    var selectedRun: TerminalRun? {
        guard let selectedRunID else { return nil }
        return runs.first { $0.id == selectedRunID }
    }

    /// The runs that failed, the way the desktop marks a red terminal tab.
    var failedCount: Int {
        runs.filter { !$0.succeeded && $0.exitCode != nil }.count
    }

    var runningCount: Int {
        runs.filter(\.isRunning).count
    }
    // MARK: - Reading a session's transcript

    @ObservationIgnored private let client = HermesClient()
    @ObservationIgnored private var loadedSessionID: String?

    /// Fill the list from a session's transcript. The terminal is reachable from
    /// the workspace tab, where no conversation is open yet, so it reads the
    /// recent session the review pane is already scoped to.
    func load(sessionID: String?, settings: AppSettings) async {
        guard let sessionID, !sessionID.isEmpty, sessionID != loadedSessionID else { return }
        loadedSessionID = sessionID
        await client.configure(baseURL: settings.normalizedServerURL, apiKey: settings.apiKey)
        guard let response = try? await client.sessionMessages(id: sessionID, limit: 200) else {
            loadedSessionID = nil
            return
        }
        runs = TerminalRunBuilder.runs(
            from: HermesTurn.transcript(from: response.messages ?? [])
        )
    }

}
