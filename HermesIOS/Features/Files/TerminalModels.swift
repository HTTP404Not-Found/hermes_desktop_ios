import Foundation

/// One command the agent ran, with the output the gateway returned.
///
/// A phone cannot host a PTY, so the terminal is a read-only transcript of the
/// shell commands the agent executed inside the workspace.
struct TerminalRun: Identifiable, Hashable {
    var id: String
    var command: String
    var stdout: String
    var stderr: String
    var exitCode: Int?
    /// Seconds the command took, when the gateway reported it.
    var duration: TimeInterval?
    var startedAt: Date?
    var isRunning: Bool

    var succeeded: Bool { exitCode == 0 }
    var hasOutput: Bool { !stdout.isEmpty || !stderr.isEmpty }

    /// The command as the shell transcript shows it.
    var promptLine: String { "$ \(command)" }

    var durationLabel: String? {
        guard let duration else { return nil }
        if duration < 1 { return String(format: "%.0f 毫秒", duration * 1000) }
        return String(format: "%.1f 秒", duration)
    }
}

/// The payload the terminal tool answers with.
struct TerminalToolPayload: Decodable {
    var output: String?
    var stdout: String?
    var stderr: String?
    var exitCode: Int?
    var durationS: Double?
    var cwd: String?
}

/// Turns the agent's tool calls into the terminal runs the desktop's rail
/// shows: the shell commands it ran and what they printed.
enum TerminalRunBuilder {
    /// The tools whose result is a terminal transcript.
    static let toolNames: Set<String> = ["terminal", "execute_code", "read_terminal"]

    static func runs(from turns: [HermesTurn]) -> [TerminalRun] {
        var output: [TerminalRun] = []
        for turn in turns {
            for call in turn.toolCalls {
                guard toolNames.contains(call.name) else { continue }
                let result = turn.toolResults[call.id]
                output.append(run(call: call, result: result))
            }
        }
        return output.sorted { $0.startedAt ?? .distantPast > $1.startedAt ?? .distantPast }
    }

    /// The shell command a tool call carried, whichever key this tool spells it
    /// with.
    static func command(from arguments: [String: HermesValue]?) -> String {
        for key in ["command", "code", "cmd"] {
            if case .string(let text)? = arguments?[key] { return text }
        }
        return ""
    }

    private static func run(call: HermesToolCall, result: HermesToolResult?) -> TerminalRun {
        let command = command(from: call.arguments)

        let payload = result.flatMap { payload(from: $0.output) }
        let stdout = payload?.stdout ?? result?.output ?? ""
        let stderr = payload?.stderr ?? ""

        return TerminalRun(
            id: call.id,
            command: command,
            stdout: stdout,
            stderr: stderr,
            exitCode: payload?.exitCode ?? (result?.isError == true ? 1 : nil),
            duration: payload?.durationS ?? call.duration,
            startedAt: call.startedAt,
            isRunning: !call.state.isTerminal
        )
    }

    private static func payload(from output: String) -> TerminalToolPayload? {
        let trimmed = output.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.hasPrefix("{") else { return nil }
        return try? HermesCoding.decoder.decode(TerminalToolPayload.self, from: Data(trimmed.utf8))
    }
}
