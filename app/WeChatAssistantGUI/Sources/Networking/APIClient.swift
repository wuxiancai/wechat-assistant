import Foundation

enum APIClientError: LocalizedError {
    case invalidURL
    case transport
    case statusCode(Int)
    case decoding

    var errorDescription: String? {
        switch self {
        case .invalidURL:
            "仅可连接微信助手的本机服务。"
        case .transport:
            "无法连接本机服务。"
        case .statusCode(let code):
            "本机服务返回 HTTP \(code)。"
        case .decoding:
            "本机服务返回的数据格式无效。"
        }
    }
}

enum LocalHTTPPolicy {
    static func permits(_ url: URL) -> Bool {
        url.scheme == "http"
            && url.host == "127.0.0.1"
            && (9100...9199).contains(url.port ?? 0)
            && url.user == nil && url.password == nil
    }
}

final class RejectHTTPRedirects: NSObject, URLSessionTaskDelegate {
    func urlSession(
        _ session: URLSession,
        task: URLSessionTask,
        willPerformHTTPRedirection response: HTTPURLResponse,
        newRequest request: URLRequest,
        completionHandler: @escaping @Sendable (URLRequest?) -> Void
    ) {
        completionHandler(nil)
    }
}

actor APIClient {
    static let defaultBaseURL = URL(string: "http://127.0.0.1:9100")!

    private let baseURL: URL
    private let session: URLSession
    private let decoder: JSONDecoder
    private let redirectPolicy = RejectHTTPRedirects()

    init(
        baseURL: URL = APIClient.defaultBaseURL,
        session: URLSession? = nil
    ) {
        self.baseURL = baseURL
        if let session {
            self.session = session
        } else {
            let configuration = URLSessionConfiguration.ephemeral
            configuration.timeoutIntervalForRequest = 20
            configuration.timeoutIntervalForResource = 30
            configuration.requestCachePolicy = .reloadIgnoringLocalCacheData
            self.session = URLSession(configuration: configuration)
        }
        self.decoder = JSONDecoder()
    }

    func health() async throws -> HealthResponse {
        try await request(path: "/api/v1/health")
    }

    func timeline(
        since: Int64,
        until: Int64,
        limit: Int = 200,
        offset: Int = 0,
        order: String = "asc",
        chatType: String? = nil,
        messageType: String? = nil
    ) async throws -> TimelineEnvelope {
        var query = [
            URLQueryItem(name: "since", value: String(since)),
            URLQueryItem(name: "until", value: String(until)),
            URLQueryItem(name: "limit", value: String(limit)),
            URLQueryItem(name: "offset", value: String(offset)),
            URLQueryItem(name: "order", value: order),
        ]
        if let chatType {
            query.append(URLQueryItem(name: "chat_type", value: chatType))
        }
        if let messageType {
            query.append(URLQueryItem(name: "type", value: messageType))
        }
        return try await request(path: "/api/v1/timeline", query: query)
    }

    func search(
        query: String,
        since: Int64? = nil,
        until: Int64? = nil,
        limit: Int = 100,
        offset: Int = 0,
        chatType: String? = nil,
        inChat: String? = nil,
        fromSender: String? = nil,
        fromMe: Bool? = nil,
        order: String = "desc"
    ) async throws -> SearchEnvelope {
        let items = Self.searchQueryItems(
            query: query,
            since: since,
            until: until,
            limit: limit,
            offset: offset,
            chatType: chatType,
            inChat: inChat,
            fromSender: fromSender,
            fromMe: fromMe,
            order: order
        )
        return try await request(path: "/api/v1/search", query: items)
    }

    nonisolated static func searchQueryItems(
        query: String,
        since: Int64? = nil,
        until: Int64? = nil,
        limit: Int = 100,
        offset: Int = 0,
        chatType: String? = nil,
        inChat: String? = nil,
        fromSender: String? = nil,
        fromMe: Bool? = nil,
        order: String = "desc"
    ) -> [URLQueryItem] {
        var items = [
            URLQueryItem(name: "q", value: query),
            URLQueryItem(name: "limit", value: String(limit)),
            URLQueryItem(name: "offset", value: String(offset)),
            URLQueryItem(name: "order", value: order),
        ]
        if let since {
            items.append(URLQueryItem(name: "since", value: String(since)))
        }
        if let until {
            items.append(URLQueryItem(name: "until", value: String(until)))
        }
        if let chatType {
            items.append(URLQueryItem(name: "chat_type", value: chatType))
        }
        if let inChat = inChat?.trimmingCharacters(in: .whitespacesAndNewlines),
           !inChat.isEmpty {
            items.append(URLQueryItem(name: "in", value: inChat))
        }
        if let fromMe {
            items.append(URLQueryItem(name: "from_me", value: fromMe ? "1" : "0"))
        }
        if fromMe != true,
           let fromSender = fromSender?.trimmingCharacters(in: .whitespacesAndNewlines),
           !fromSender.isEmpty {
            items.append(URLQueryItem(name: "from", value: fromSender))
        }
        return items
    }

    nonisolated static func decode<T: Decodable>(
        _ type: T.Type,
        from data: Data
    ) throws -> T {
        do {
            return try JSONDecoder().decode(type, from: data)
        } catch {
            throw APIClientError.decoding
        }
    }

    private func request<T: Decodable>(
        path: String,
        query: [URLQueryItem] = []
    ) async throws -> T {
        guard var components = URLComponents(
            url: baseURL.appendingPathComponent(path),
            resolvingAgainstBaseURL: false
        ) else {
            throw APIClientError.invalidURL
        }
        components.queryItems = query.isEmpty ? nil : query
        guard let url = components.url, LocalHTTPPolicy.permits(url) else {
            throw APIClientError.invalidURL
        }

        var request = URLRequest(url: url)
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.cachePolicy = .reloadIgnoringLocalCacheData

        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await session.data(for: request, delegate: redirectPolicy)
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            if Task.isCancelled { throw CancellationError() }
            throw APIClientError.transport
        }
        guard let http = response as? HTTPURLResponse else {
            throw APIClientError.transport
        }
        guard (200..<300).contains(http.statusCode) else {
            throw APIClientError.statusCode(http.statusCode)
        }
        do {
            return try decoder.decode(T.self, from: data)
        } catch {
            throw APIClientError.decoding
        }
    }
}
