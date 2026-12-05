import Foundation

struct ConnectionConfig: Codable, Equatable {
    var host: String = "127.0.0.1"
    var port: Int = 8081
    var username: String = "user"
    var password: String = "pass"
}

enum APIError: LocalizedError {
    case unauthorized
    case http(Int, String)
    case badResponse

    var errorDescription: String? {
        switch self {
        case .unauthorized: return "Credenziali API non valide (401)."
        case .http(let code, let body):
            let b = body.trimmingCharacters(in: .whitespacesAndNewlines)
            return b.isEmpty ? "Errore HTTP \(code)" : b
        case .badResponse: return "Risposta non valida da bettercap."
        }
    }
}

/// Thin client for bettercap's api.rest module.
final class APIClient: @unchecked Sendable {
    let config: ConnectionConfig
    private let session: URLSession

    init(config: ConnectionConfig) {
        self.config = config
        let c = URLSessionConfiguration.ephemeral
        c.timeoutIntervalForRequest = 15
        c.httpMaximumConnectionsPerHost = 4
        session = URLSession(configuration: c)
    }

    var baseURL: URL { URL(string: "http://\(config.host):\(config.port)")! }

    var authorization: String {
        let token = Data("\(config.username):\(config.password)".utf8).base64EncodedString()
        return "Basic \(token)"
    }

    func request(_ path: String, method: String = "GET", body: Data? = nil, timeout: TimeInterval = 15) -> URLRequest {
        var r = URLRequest(url: URL(string: path, relativeTo: baseURL)!)
        r.httpMethod = method
        r.timeoutInterval = timeout
        r.setValue(authorization, forHTTPHeaderField: "Authorization")
        if let body {
            r.httpBody = body
            r.setValue("application/json", forHTTPHeaderField: "Content-Type")
        }
        return r
    }

    private func perform(_ req: URLRequest) async throws -> Data {
        let (data, resp) = try await session.data(for: req)
        guard let http = resp as? HTTPURLResponse else { throw APIError.badResponse }
        if http.statusCode == 401 { throw APIError.unauthorized }
        guard (200..<300).contains(http.statusCode) else {
            throw APIError.http(http.statusCode, String(data: data, encoding: .utf8) ?? "")
        }
        return data
    }

    func fetchSession() async throws -> BCSession {
        let data = try await perform(request("/api/session"))
        return try JSONDecoder().decode(BCSession.self, from: data)
    }

    /// Runs one or more commands (separated by ;) and returns the captured output.
    @discardableResult
    func run(_ command: String, timeout: TimeInterval = 60) async throws -> String {
        let body = try JSONSerialization.data(withJSONObject: ["cmd": command])
        let data = try await perform(request("/api/session", method: "POST", body: body, timeout: timeout))
        struct Resp: Decodable { var success: Bool?; var msg: String? }
        let r = try? JSONDecoder().decode(Resp.self, from: data)
        return r?.msg ?? ""
    }

    func fetchEvents(limit: Int = 500) async throws -> [BCEvent] {
        let data = try await perform(request("/api/events?n=\(limit)"))
        return try JSONDecoder().decode([BCEvent].self, from: data)
    }

    func clearEvents() async throws {
        _ = try await perform(request("/api/events", method: "DELETE"))
    }

    /// Blocking variant used while the app is terminating.
    func runSync(_ command: String, timeout: TimeInterval = 3) {
        guard let body = try? JSONSerialization.data(withJSONObject: ["cmd": command]) else { return }
        let sem = DispatchSemaphore(value: 0)
        let task = session.dataTask(with: request("/api/session", method: "POST", body: body, timeout: timeout)) { _, _, _ in
            sem.signal()
        }
        task.resume()
        _ = sem.wait(timeout: .now() + timeout)
    }
}

/// Receives bettercap events, either through the websocket stream
/// (when api.rest.websocket is true) or by polling /api/events.
@MainActor
final class EventStream {
    private var loop: Task<Void, Never>?
    private var socket: URLSessionWebSocketTask?
    private var seen: [String] = []
    private var seenSet: Set<String> = []

    var onEvents: (([BCEvent]) -> Void)?
    var onStatus: ((String) -> Void)?

    func start(client: APIClient, websocket: Bool) {
        stop()
        if websocket {
            loop = Task { [weak self] in await self?.websocketLoop(client) }
        } else {
            loop = Task { [weak self] in await self?.pollLoop(client) }
        }
    }

    func stop() {
        loop?.cancel()
        loop = nil
        socket?.cancel(with: .goingAway, reason: nil)
        socket = nil
    }

    private func websocketLoop(_ client: APIClient) async {
        let decoder = JSONDecoder()
        while !Task.isCancelled {
            var comps = URLComponents(url: client.baseURL, resolvingAgainstBaseURL: false)!
            comps.scheme = "ws"
            comps.path = "/api/events"
            var req = URLRequest(url: comps.url!)
            req.setValue(client.authorization, forHTTPHeaderField: "Authorization")
            let ws = URLSession.shared.webSocketTask(with: req)
            socket = ws
            ws.resume()
            onStatus?("websocket")

            let pinger = Task {
                while !Task.isCancelled {
                    try? await Task.sleep(for: .seconds(25))
                    ws.sendPing { _ in }
                }
            }
            do {
                while !Task.isCancelled {
                    let msg = try await ws.receive()
                    var data: Data?
                    switch msg {
                    case .string(let s): data = Data(s.utf8)
                    case .data(let d): data = d
                    @unknown default: break
                    }
                    if let data, let ev = try? decoder.decode(BCEvent.self, from: data) {
                        onEvents?([ev])
                    }
                }
            } catch {
                onStatus?("riconnessione…")
            }
            pinger.cancel()
            ws.cancel(with: .goingAway, reason: nil)
            if Task.isCancelled { break }
            try? await Task.sleep(for: .seconds(2))
        }
    }

    private func pollLoop(_ client: APIClient) async {
        onStatus?("polling")
        while !Task.isCancelled {
            if let events = try? await client.fetchEvents(limit: 300) {
                var fresh: [BCEvent] = []
                for e in events where !seenSet.contains(e.dedupKey) {
                    fresh.append(e)
                    remember(e.dedupKey)
                }
                if !fresh.isEmpty { onEvents?(fresh) }
            }
            try? await Task.sleep(for: .seconds(1))
        }
    }

    private func remember(_ key: String) {
        seen.append(key)
        seenSet.insert(key)
        if seen.count > 5000 {
            let drop = seen.prefix(1000)
            drop.forEach { seenSet.remove($0) }
            seen.removeFirst(1000)
        }
    }
}
