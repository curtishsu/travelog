import Foundation

/// Sends requests to the Travelog web app, whose server encrypts and decrypts journal text.
struct WebAPI: Sendable {
    let baseURL: URL
    var session = URLSession(configuration: .ephemeral)
    /// The signed-in person's current token.
    let accessToken: @Sendable () async throws -> String

    func get<Response: Decodable>(_ path: String, query: [String: String] = [:]) async throws -> Response {
        try Self.decode(try await data(path, query: query))
    }

    /// The response as it arrived, for saving on the phone.
    func data(_ path: String, query: [String: String] = [:]) async throws -> Data {
        try await run(try await request("GET", path, query: query))
    }

    func send<Response: Decodable>(_ method: String, _ path: String, body: some Encodable) async throws -> Response {
        var request = try await request(method, path)
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONEncoder().encode(body)
        return try Self.decode(try await run(request))
    }

    func delete(_ path: String) async throws {
        _ = try await run(try await request("DELETE", path))
    }

    /// Uploads one JPEG with form fields. `progress` goes from 0 to 1.
    func upload<Response: Decodable>(
        _ path: String,
        jpeg: Data,
        fields: [String: String],
        progress: @escaping @Sendable (Double) -> Void
    ) async throws -> Response {
        let boundary = "passport-\(UUID().uuidString)"
        var request = try await request("POST", path)
        request.timeoutInterval = 120
        request.setValue("multipart/form-data; boundary=\(boundary)", forHTTPHeaderField: "Content-Type")
        var body = Data()
        for (name, value) in fields.sorted(by: { $0.key < $1.key }) {
            body.append(Data("--\(boundary)\r\nContent-Disposition: form-data; name=\"\(name)\"\r\n\r\n\(value)\r\n".utf8))
        }
        body.append(Data("--\(boundary)\r\nContent-Disposition: form-data; name=\"file\"; filename=\"photo.jpg\"\r\nContent-Type: image/jpeg\r\n\r\n".utf8))
        body.append(jpeg)
        body.append(Data("\r\n--\(boundary)--\r\n".utf8))
        return try Self.decode(try await run(request, uploading: body, progress: progress))
    }

    private func request(_ method: String, _ path: String, query: [String: String] = [:]) async throws -> URLRequest {
        var components = URLComponents(url: baseURL.appending(path: path), resolvingAgainstBaseURL: false)
        if !query.isEmpty {
            components?.queryItems = query.sorted { $0.key < $1.key }.map(URLQueryItem.init(name:value:))
            // The server would read a plain "+" as a space.
            let encoded = components?.percentEncodedQuery?.replacingOccurrences(of: "+", with: "%2B")
            components?.percentEncodedQuery = encoded
        }
        guard let url = components?.url else { throw URLError(.badURL) }
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData)
        request.httpMethod = method
        request.setValue("Bearer \(try await accessToken())", forHTTPHeaderField: "Authorization")
        return request
    }

    private func run(
        _ request: URLRequest,
        uploading body: Data? = nil,
        progress: @escaping @Sendable (Double) -> Void = { _ in }
    ) async throws -> Data {
        let data: Data
        let response: URLResponse
        do {
            if let body {
                (data, response) = try await session.upload(for: request, from: body, delegate: UploadProgress(progress))
            } else {
                (data, response) = try await session.data(for: request)
            }
        } catch let error as URLError where request.httpMethod != "GET" && [.timedOut, .networkConnectionLost].contains(error.code) {
            // The server may have finished anyway, so trying again could add the same thing twice.
            throw APIError(message: "The connection dropped before the server answered. Refresh to check whether it saved before trying again.", mayHaveSaved: true)
        }
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard (200..<300).contains(status) else { throw APIError(status: status, body: data) }
        return data
    }

    private static func decode<Response: Decodable>(_ data: Data) throws -> Response {
        do {
            return try JSONDecoder().decode(Response.self, from: data)
        } catch {
            throw APIError(message: "The Travelog server sent an answer this version of the app can't read.", mayHaveSaved: true)
        }
    }
}

struct APIError: LocalizedError, Equatable {
    let message: String
    /// Nil when the server didn't answer.
    private(set) var status: Int?
    /// The server's own words, before anything was added.
    private(set) var serverMessage: String?
    /// The server may have saved the change, or part of it, even though this failed.
    private(set) var mayHaveSaved = false
    var errorDescription: String? { message }

    init(message: String, mayHaveSaved: Bool = false) {
        self.message = message
        self.mayHaveSaved = mayHaveSaved
    }

    init(status: Int, body: Data) {
        self.status = status
        mayHaveSaved = status >= 500
        guard let error = try? JSONDecoder().decode(ErrorBody.self, from: body) else {
            message = status == 413
                ? "That's too large to upload."
                : "The Travelog server returned an error (\(status))."
            return
        }
        serverMessage = error.error
        if status == 401 {
            message = "The server didn't accept your sign-in. Sign out and back in, then try again."
        } else if let days = error.issues?.daysWithContent, !days.isEmpty {
            message = "\(error.error) \(days.map(TripDates.day).joined(separator: "; "))"
        } else {
            message = ([error.error] + (error.issues?.fieldErrors ?? [:]).sorted { $0.key < $1.key }.flatMap(\.value))
                .joined(separator: " ")
        }
    }

    private struct ErrorBody: Decodable {
        let error: String
        let issues: Issues?

        enum CodingKeys: String, CodingKey { case error, issues }

        init(from decoder: Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            error = try container.decode(String.self, forKey: .error)
            // Extra details come in several shapes. The main message is still useful without them.
            issues = try? container.decode(Issues.self, forKey: .issues)
        }
    }

    private struct Issues: Decodable {
        let daysWithContent: [String]?
        let fieldErrors: [String: [String]]?
    }
}

private final class UploadProgress: NSObject, URLSessionTaskDelegate {
    private let report: @Sendable (Double) -> Void

    init(_ report: @escaping @Sendable (Double) -> Void) { self.report = report }

    func urlSession(
        _ session: URLSession,
        task: URLSessionTask,
        didSendBodyData bytesSent: Int64,
        totalBytesSent: Int64,
        totalBytesExpectedToSend: Int64
    ) {
        guard totalBytesExpectedToSend > 0 else { return }
        report(Double(totalBytesSent) / Double(totalBytesExpectedToSend))
    }
}
