import Foundation

struct SSEMessagePayload: Decodable, Sendable {
    let talker: String
    let talkerDisplayName: String
    let messages: [TimelineMessage]
    let anchorSortSeq: Int64?

    enum CodingKeys: String, CodingKey {
        case talker
        case talkerDisplayName = "talker_display_name"
        case messages
        case anchorSortSeq = "anchor_sort_seq"
    }
}

struct SSESessionPayload: Decodable, Sendable {
    let displayName: String?
    let detectedAt: Int64?
    let lastSortSeq: Int64?

    enum CodingKeys: String, CodingKey {
        case displayName = "display_name"
        case detectedAt = "detected_at"
        case lastSortSeq = "last_sort_seq"
    }
}

enum SSEEvent: Sendable {
    case connected
    case message(SSEMessagePayload)
    case session(SSESessionPayload)
    case heartbeat
    case unknown(String)
}

struct SSEParser {
    private var eventName = ""
    private var dataLines: [String] = []

    mutating func consume(line rawLine: String) -> SSEEvent? {
        let line = rawLine.trimmingCharacters(in: .newlines)
        if line.isEmpty {
            defer {
                eventName = ""
                dataLines.removeAll(keepingCapacity: true)
            }
            guard !dataLines.isEmpty else {
                return nil
            }
            return decode(event: eventName, data: dataLines.joined(separator: "\n"))
        }
        if line.hasPrefix(":") {
            return nil
        }
        if line.hasPrefix("event:") {
            eventName = String(line.dropFirst(6)).trimmingCharacters(in: .whitespaces)
            return nil
        }
        if line.hasPrefix("data:") {
            dataLines.append(String(line.dropFirst(5)).trimmingCharacters(in: .whitespaces))
        }
        return nil
    }

    private func decode(event: String, data: String) -> SSEEvent? {
        guard let payload = data.data(using: .utf8) else {
            return nil
        }
        switch event {
        case "message":
            return try? .message(JSONDecoder().decode(SSEMessagePayload.self, from: payload))
        case "session":
            return (try? JSONDecoder().decode(SSESessionPayload.self, from: payload))
                .map(SSEEvent.session)
        case "heartbeat":
            return .heartbeat
        default:
            return .unknown(event)
        }
    }
}

enum ReconnectPolicy {
    static func delay(forAttempt attempt: Int) -> Int {
        switch max(0, attempt) {
        case 0: 1
        case 1: 2
        case 2: 4
        case 3: 8
        case 4: 16
        default: 30
        }
    }
}

actor SSEClient {
    private let url: URL
    private let session: URLSession
    private let redirectPolicy = RejectHTTPRedirects()

    init(
        baseURL: URL = APIClient.defaultBaseURL,
        session: URLSession? = nil
    ) {
        self.url = baseURL.appendingPathComponent("/api/v1/events")
        if let session {
            self.session = session
        } else {
            let configuration = URLSessionConfiguration.ephemeral
            configuration.timeoutIntervalForRequest = 90
            configuration.timeoutIntervalForResource = .infinity
            configuration.requestCachePolicy = .reloadIgnoringLocalCacheData
            self.session = URLSession(configuration: configuration)
        }
    }

    func events() -> AsyncThrowingStream<SSEEvent, Error> {
        AsyncThrowingStream { continuation in
            let task = Task {
                do {
                    guard LocalHTTPPolicy.permits(url) else {
                        throw APIClientError.invalidURL
                    }
                    var request = URLRequest(url: url)
                    request.setValue("text/event-stream", forHTTPHeaderField: "Accept")
                    request.timeoutInterval = 90
                    let (bytes, response) = try await session.bytes(for: request, delegate: redirectPolicy)
                    guard let http = response as? HTTPURLResponse else {
                        throw APIClientError.transport
                    }
                    continuation.yield(try Self.connectionEvent(statusCode: http.statusCode))
                    var parser = SSEParser()
                    for try await line in bytes.lines {
                        try Task.checkCancellation()
                        if let event = parser.consume(line: line) {
                            continuation.yield(event)
                        }
                    }
                    continuation.finish(throwing: APIClientError.transport)
                } catch is CancellationError {
                    continuation.finish()
                } catch {
                    if Task.isCancelled {
                        continuation.finish()
                    } else {
                        continuation.finish(throwing: error as? APIClientError ?? .transport)
                    }
                }
            }
            continuation.onTermination = { _ in
                task.cancel()
            }
        }
    }

    nonisolated static func connectionEvent(statusCode: Int) throws -> SSEEvent {
        guard (200..<300).contains(statusCode) else {
            throw APIClientError.statusCode(statusCode)
        }
        return .connected
    }
}
