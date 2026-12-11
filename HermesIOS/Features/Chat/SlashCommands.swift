import Foundation

// MARK: - The mutation RPC

extension HermesGatewaySocket {
    /// `session.mutate` — the fenced write the slash commands go through.
    ///
    /// A rename, rewind, compression, branch or model switch on a live
    /// session is one call: the gateway wants the whole write under one
    /// identity, the revision it must find, and the payload the operation
    /// reads (gateway/session_mutations.py). The phone's REST route
    /// (`PATCH /api/sessions/{id}`) carries the same identity but only speaks
    /// metadata; the rest are this call.
    func sessionMutate(
        sessionID: String,
        identity: SessionMutationIdentity,
        operation: String,
        payload: [String: HermesValue]
    ) async throws -> HermesValue {
        var params: [String: HermesValue] = [
            "session_id": .string(sessionID),
            "request_id": .string(identity.requestID),
            "expected_revision": .number(Double(identity.expectedRevision)),
            "operation": .string(operation),
            "payload": .object(payload),
        ]
        // Only a metadata edit skips the generation fence. `rename` is the one
        // operation in the gateway's `_METADATA` set, so it carries no
        // `expected_generation`; every other operation is fenced on it, and a
        // rename that presented one could be refused as a stale generation.
        if operation != "rename", let generation = identity.expectedGeneration {
            params["expected_generation"] = .number(Double(generation))
        }
        return try await call("session.mutate", params: params)
    }
}

/// The identity a fenced write carries.
///
/// The gateway refuses a write without one (`mutation_identity_required`,
/// hermes_cli/web_server_sessions.py), and the revision is what makes the
/// write fail rather than overwrite a change another client made.
struct SessionMutationIdentity: Hashable {
    var requestID: String
    var expectedRevision: Int
    /// Nil when the session carries no generation. A rename is the one
    /// operation that writes without one, so the caller leaves it out.
    var expectedGeneration: Int? = nil
}

// MARK: - The commands

/// A slash command the phone runs itself.
///
/// The desktop routes these without asking the agent
/// (apps/desktop/src/app/session/hooks/use-prompt-actions/slash-session-commands.ts,
/// and the gateway's own table in hermes_cli/gateway_chat_commands.py):
/// `/stop` is an interrupt, `/new` a fresh session, `/title` a rename,
/// `/undo` and `/retry` a rewind, `/compress` a compression, `/branch` a
/// branch and `/model` a switch. Typed into the composer they are operations,
/// not text — sending them as a prompt only feeds "/undo" to the model.
///
/// `/steer`, `/queue` and `/usage` are parsed as well: the first two are
/// operations on the running turn and on the owner's queue, the third is the
/// gateway's own usage report. The bare `/model` IS parsed — it opens the
/// model picker, the way the desktop's does.
enum SlashCommand: Equatable {
    /// Stop the running turn.
    case stop
    /// Start a fresh conversation.
    case newSession
    /// Rename the conversation; nil asks for the current name.
    case title(String?)
    /// Rewind the conversation by whole user turns.
    case undo(turnsBack: Int)
    /// Rewind the newest user turn and resend its text.
    case retry
    /// Compress the conversation's context.
    case compress(preview: Bool, keepLast: Int?)
    /// Branch the conversation into a new one. The gateway's branch copies
    /// the transcript as it stands and carries no title.
    case branch
    /// Switch this conversation's model; an empty name opens the model picker.
    case model(name: String)
    /// Steer the running turn; nil asks for the usage hint.
    case steer(String?)
    /// Queue a prompt for the next turn; nil reports the queue's size.
    case queue(String?)
    /// The last turn's usage report.
    case usage
    /// What the phone can do, without asking the agent.
    case help

    /// What this deployment offers, read off the text the reader typed.
    ///
    /// `nil` means the text is not one of these commands and belongs to the
    /// agent — a skill, a goal command, or plain words.
    static func parse(_ text: String) -> SlashCommand? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.hasPrefix("/") else { return nil }
        let body = trimmed.dropFirst()
        let word = body.split(separator: " ", maxSplits: 1, omittingEmptySubsequences: false).first.map(String.init) ?? ""
        let rest = body.dropFirst(word.count).trimmingCharacters(in: .whitespaces)
        switch word.lowercased() {
        case "stop":
            return .stop
        case "new", "clear", "reset":
            return .newSession
        case "title":
            return .title(rest.isEmpty ? nil : rest)
        case "undo":
            return .undo(turnsBack: max(1, Int(rest) ?? 1))
        case "retry":
            return .retry
        case "compress", "compact":
            // `--preview` is a read-only look and `here N` a boundary; the
            // gateway parses the same flags (session_mutation_compress.py).
            let flags = rest.split(separator: " ").map(String.init)
            let preview = flags.contains("--preview")
            var keepLast: Int? = nil
            if let index = flags.firstIndex(of: "here"), flags.count > index + 1 {
                keepLast = Int(flags[index + 1])
            }
            return .compress(preview: preview, keepLast: keepLast)
        case "branch":
            return .branch
        case "model":
            // A bare `/model` is a usage hint, not a switch: the phone has no
            // picker to open from here, so it names the setting instead of
            // handing "/model" to the model.
            return .model(name: rest)
        case "steer":
            return .steer(rest.isEmpty ? nil : rest)
        case "queue":
            return .queue(rest.isEmpty ? nil : rest)
        case "usage":
            return .usage
        case "help":
            return .help
        default:
            return nil
        }
    }
}
