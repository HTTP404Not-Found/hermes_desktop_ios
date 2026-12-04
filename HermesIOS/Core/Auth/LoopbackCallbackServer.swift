import Foundation
import Network

/// The loopback listener the gateway's sign-in redirects back to.
///
/// The gateway refuses any redirect that is not `http://127.0.0.1:<port>/…`
/// (RFC 8252 §7.3, no custom schemes), so the app runs this tiny server for the
/// length of one sign-in and takes the authorization code off the first request
/// it answers.
@MainActor
final class LoopbackCallbackServer {

    enum Failure: LocalizedError {
        case couldNotStart(String)
        case alreadyRunning

        var errorDescription: String? {
            switch self {
            case .couldNotStart(let detail): return "無法在本機開啟回呼埠：\(detail)"
            case .alreadyRunning: return "已經有一個登入正在進行。"
            }
        }
    }

    private var listener: NWListener?
    private var onCode: ((String, String?) -> Void)?
    private var onFailure: ((String) -> Void)?
    private var readyContinuation: CheckedContinuation<UInt16, Error>?

    /// The port the redirect URI must name. Only valid after `start`.
    private(set) var port: UInt16?

    var redirectURI: String? {
        guard let port else { return nil }
        return "http://127.0.0.1:\(port)/callback"
    }

    /// Answer the callback page so the browser tab can be closed.
    private static let donePage = """
    <!doctype html><html lang="zh-Hant"><meta name="viewport" content="width=device-width,initial-scale=1">
    <title>Hermes</title>
    <body style="font:16px -apple-system;padding:48px 24px;text-align:center;color:#111">
    <h2 style="font-weight:600">已登入 Hermes</h2>
    <p style="color:#666">可以關閉這個視窗，回到 App 繼續。</p>
    </body></html>
    """

    /// Start listening and wait until the port is actually assigned: the
    /// redirect URI has to name it before the browser is opened.
    func start(
        onCode: @escaping (String, String?) -> Void,
        onFailure: @escaping (String) -> Void
    ) async throws -> UInt16 {
        guard listener == nil else { throw Failure.alreadyRunning }
        self.onCode = onCode
        self.onFailure = onFailure

        let parameters = NWParameters.tcp
        parameters.allowLocalEndpointReuse = true
        // Loopback only: the gateway validates that the redirect host is an IP
        // literal on the loopback interface, and a wider bind would ask the user
        // for Local Network permission for no reason.
        parameters.requiredInterfaceType = .loopback

        let listener: NWListener
        do {
            listener = try NWListener(using: parameters)
        } catch {
            throw Failure.couldNotStart(error.localizedDescription)
        }
        self.listener = listener

        listener.stateUpdateHandler = { [weak self] state in
            Task { @MainActor in
                switch state {
                case .ready:
                    let assigned = listener.port?.rawValue ?? 0
                    self?.port = assigned
                    self?.readyContinuation?.resume(returning: assigned)
                    self?.readyContinuation = nil
                case .failed(let error):
                    self?.finish()
                    self?.readyContinuation?.resume(throwing: Failure.couldNotStart(error.localizedDescription))
                    self?.readyContinuation = nil
                    self?.onFailure?(error.localizedDescription)
                default:
                    break
                }
            }
        }

        listener.newConnectionHandler = { [weak self] connection in
            Task { @MainActor in self?.serve(connection) }
        }

        return try await withCheckedThrowingContinuation { continuation in
            readyContinuation = continuation
            listener.start(queue: .main)
        }
    }

    /// Point the handlers at the attempt that is about to open the browser.
    func setHandlers(
        onCode: @escaping (String, String?) -> Void,
        onFailure: @escaping (String) -> Void
    ) {
        self.onCode = onCode
        self.onFailure = onFailure
    }

    func stop() {
        finish()
        onCode = nil
        onFailure = nil
    }

    private func finish() {
        listener?.cancel()
        listener = nil
        port = nil
    }

    private func serve(_ connection: NWConnection) {
        connection.start(queue: .main)
        receive(on: connection, buffer: Data())
    }

    /// Read until the end of the request head, then answer and hand over the code.
    private func receive(on connection: NWConnection, buffer: Data) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 8192) { [weak self] data, _, isComplete, error in
            Task { @MainActor in
                guard let self else { return }
                var buffer = buffer
                if let data { buffer.append(data) }

                if error != nil || (isComplete && buffer.isEmpty) {
                    connection.cancel()
                    return
                }

                if let head = String(data: buffer, encoding: .utf8),
                   let range = head.range(of: "\r\n") {
                    let requestLine = String(head[..<range.lowerBound])
                    self.answer(connection, requestLine: requestLine)
                    return
                }
                self.receive(on: connection, buffer: buffer)
            }
        }
    }

    private func answer(_ connection: NWConnection, requestLine: String) {
        let parts = requestLine.split(separator: " ")
        guard parts.count >= 2, let components = URLComponents(string: "http://127.0.0.1\(parts[1])") else {
            respond(connection, status: "400 Bad Request")
            return
        }
        let code = components.queryItems?.first { $0.name == "code" }?.value
        let state = components.queryItems?.first { $0.name == "state" }?.value
        let error = components.queryItems?.first { $0.name == "error" }?.value

        respond(connection, status: "200 OK", body: Self.donePage)
        finish()

        if let code, !code.isEmpty {
            onCode?(code, state)
        } else {
            onFailure?(error.map { "登入沒有完成（\($0)）。" } ?? "登入沒有完成，沒有取得授權碼。")
        }
    }

    private func respond(_ connection: NWConnection, status: String, body: String = "OK") {
        let payload = Data(body.utf8)
        var response = "HTTP/1.1 \(status)\r\n"
        response += "Content-Type: text/html; charset=utf-8\r\n"
        response += "Content-Length: \(payload.count)\r\n"
        response += "Connection: close\r\n\r\n"
        var data = Data(response.utf8)
        data.append(payload)
        connection.send(content: data, completion: .contentProcessed { _ in
            connection.cancel()
        })
    }
}
