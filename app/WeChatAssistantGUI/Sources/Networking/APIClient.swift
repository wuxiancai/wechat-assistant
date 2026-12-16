import Foundation

enum APIClientError: LocalizedError {
    case invalidURL
    case transport(String)
    case statusCode(Int, String)
    case decoding(String)

    var errorDescription: String? {
        switch self {
        case .invalidURL:
            "本机服务地址无效。"
        case .transport(let message):
            "无法连接本机服务：\(message)"
        case .statusCode(let code, let detail):
            "本机服务返回 HTTP \(code)：\(detail)"
        case .decoding(let message):
            "本机服务数据格式无效：\(message)"
        }
    }
}

actor APIClient {
    static let defaultBaseURL = URL(string: "http://127.0.0.1:9100")!

    private let baseURL: URL
    private let session: URLSession
    private let decoder: JSONDecoder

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
        chatType: String? = nil
    ) async throws -> SearchEnvelope {
        var items = [
            URLQueryItem(name: "q", value: query),
            URLQueryItem(name: "limit", value: String(limit)),
            URLQueryItem(name: "offset", value: String(offset)),
            URLQueryItem(name: "order", value: "desc"),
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
        return try await request(path: "/api/v1/search", query: items)
    }

    nonisolated static func decode<T: Decodable>(
        _ type: T.Type,
        from data: Data
    ) throws -> T {
        do {
            return try JSONDecoder().decode(type, from: data)
        } catch {
            throw APIClientError.decoding(error.localizedDescription)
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
        guard let url = components.url else {
            throw APIClientError.invalidURL
        }

        var request = URLRequest(url: url)
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.cachePolicy = .reloadIgnoringLocalCacheData

        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await session.data(for: request)
        } catch {
            throw APIClientError.transport(error.localizedDescription)
        }
        guard let http = response as? HTTPURLResponse else {
            throw APIClientError.transport("没有 HTTP 响应")
        }
        guard (200..<300).contains(http.statusCode) else {
            let detail = String(data: data, encoding: .utf8) ?? ""
            throw APIClientError.statusCode(http.statusCode, detail)
        }
        do {
            return try decoder.decode(T.self, from: data)
        } catch {
            throw APIClientError.decoding(error.localizedDescription)
        }
    }
}
