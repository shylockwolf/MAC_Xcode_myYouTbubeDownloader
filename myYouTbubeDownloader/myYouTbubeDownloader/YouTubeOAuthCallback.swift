import Foundation
import Network

nonisolated enum YouTubeOAuthCallback {
    private enum Event: Sendable {
        case listening(UInt16)
        case code(String)
    }

    private static let path = "/oauth2/callback"
    private static let queue = DispatchQueue(label: "youtube.oauth.callback")
    private static let maxHeaderSize = 8192

    @MainActor
    static func receive(
        state expectedState: String, open: (URL) throws -> Void
    ) async throws -> (code: String, redirect: URL) {
        let parameters = NWParameters.tcp
        parameters.requiredLocalEndpoint = .hostPort(host: "127.0.0.1", port: .any)
        let listener: NWListener
        do {
            listener = try NWListener(using: parameters)
        } catch {
            throw YouTubeOAuthError.callbackUnavailable
        }
        let (events, continuation) = AsyncThrowingStream<Event, Error>.makeStream()
        let timeout = DispatchWorkItem { continuation.finish(throwing: YouTubeOAuthError.authorizationTimedOut) }
        defer {
            listener.cancel()
            timeout.cancel()
            continuation.finish()
        }
        listener.stateUpdateHandler = { [weak listener] state in
            switch state {
            case .ready:
                if let port = listener?.port?.rawValue { continuation.yield(.listening(port)) }
                else { continuation.finish(throwing: YouTubeOAuthError.callbackUnavailable) }
            case .failed:
                continuation.finish(throwing: YouTubeOAuthError.callbackUnavailable)
            case .cancelled:
                continuation.finish()
            default:
                break
            }
        }
        listener.newConnectionHandler = { connection in
            connection.start(queue: queue)
            queue.asyncAfter(deadline: .now() + 5) { connection.cancel() }
            readRequest(connection, state: expectedState, continuation: continuation)
        }
        listener.start(queue: queue)
        queue.asyncAfter(deadline: .now() + 180, execute: timeout)

        var redirect: URL?
        for try await event in events {
            try Task.checkCancellation()
            switch event {
            case .listening(let port):
                guard redirect == nil, let address = URL(string: "http://127.0.0.1:\(port)\(path)") else { continue }
                redirect = address
                try open(address)
            case .code(let code):
                if let redirect { return (code, redirect) }
            }
        }
        try Task.checkCancellation()
        throw YouTubeOAuthError.callbackUnavailable
    }

    private static func readRequest(
        _ connection: NWConnection, bytes: Data = Data(), state: String,
        continuation: AsyncThrowingStream<Event, Error>.Continuation
    ) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: maxHeaderSize - bytes.count) { data, _, ended, error in
            guard error == nil, let data, !data.isEmpty else {
                connection.cancel()
                return
            }
            let received = bytes + data
            if let end = received.range(of: Data([13, 10, 13, 10])) {
                respond(connection, header: received[..<end.lowerBound], state: state, continuation: continuation)
            } else if !ended, received.count < maxHeaderSize {
                readRequest(connection, bytes: received, state: state, continuation: continuation)
            } else {
                connection.cancel()
            }
        }
    }

    private static func respond(
        _ connection: NWConnection, header: Data, state: String,
        continuation: AsyncThrowingStream<Event, Error>.Continuation
    ) {
        let line = String(decoding: header, as: UTF8.self).components(separatedBy: "\r\n").first
        let request = line?.split(separator: " ") ?? []
        guard request.count == 3, request[0] == "GET",
              let url = URLComponents(string: String(request[1])), url.host == nil, url.path == path,
              let query = url.queryItems,
              query.filter({ $0.name == "state" }).map(\.value) == [state] else {
            reply(connection, status: "400 Bad Request", message: "Invalid authorization callback.") {}
            return
        }
        let codes = query.filter { $0.name == "code" }
        let errors = query.filter { $0.name == "error" }
        if codes.count == 1, errors.isEmpty, let code = codes[0].value, !code.isEmpty {
            reply(connection, status: "200 OK", message: "授权响应已收到，请返回下载器。") {
                continuation.yield(.code(code))
            }
        } else if errors.count == 1, codes.isEmpty {
            reply(connection, status: "400 Bad Request", message: "Google 授权未完成，请返回下载器。") {
                continuation.finish(throwing: YouTubeOAuthError.authorizationDenied)
            }
        } else {
            reply(connection, status: "400 Bad Request", message: "Invalid authorization callback.") {}
        }
    }

    private static func reply(
        _ connection: NWConnection, status: String, message: String, then: @escaping @Sendable () -> Void
    ) {
        let response = "HTTP/1.1 \(status)\r\nContent-Type: text/plain; charset=utf-8\r\n"
            + "Content-Length: \(message.utf8.count)\r\nCache-Control: no-store\r\nReferrer-Policy: no-referrer\r\n"
            + "Connection: close\r\n\r\n\(message)"
        connection.send(content: Data(response.utf8), completion: .contentProcessed { _ in
            connection.cancel()
            then()
        })
    }
}
