import Foundation

enum VaaniBetaError: LocalizedError {
    case missingConfiguration, missingSession, invalidEndpoint, invalidResponse
    case service(status: Int, message: String)

    var errorDescription: String? {
        switch self {
        case .missingConfiguration: return "Add the Vaani beta API address in Settings."
        case .missingSession: return "Sign in to Vaani Cloud in Settings."
        case .invalidEndpoint: return "The Vaani beta API address is invalid."
        case .invalidResponse: return "Vaani returned an unreadable transcription response."
        case .service(let status, _):
            switch status {
            case 401: return "Your Vaani Cloud session expired. Sign in again."
            case 413: return "That recording is too long for the beta service."
            case 429: return "Beta quota reached. Please try again later."
            case 502, 503: return "Vaani transcription is temporarily unavailable."
            default: return "Vaani beta service error (\(status))."
            }
        }
    }
}

struct VaaniBetaTranscriber {
    private struct SessionReply: Decodable { let accessToken: String; let expiresIn: TimeInterval }
    private struct Reply: Decodable { let transcript: String }
    struct Usage: Decodable {
        let today: Int
        let dailyLimit: Int
    }

    func startSession(endpoint: String, username: String, password: String, create: Bool) async throws -> Date {
        guard let baseURL = Self.normalizedURL(endpoint) else { throw VaaniBetaError.invalidEndpoint }
        var request = URLRequest(url: baseURL.appending(path: create ? "v1/accounts" : "v1/auth/session"))
        request.httpMethod = "POST"
        request.timeoutInterval = 20
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONEncoder().encode(["username": username, "password": password])
        let (data, response) = try await URLSession.shared.data(for: request, delegate: RejectRedirects())
        guard let http = response as? HTTPURLResponse else { throw VaaniBetaError.invalidResponse }
        switch http.statusCode {
        case 200, 201: break
        case 400: throw AccountError("Use a 3–32 character username and a password of at least 12 characters.")
        case 401: throw AccountError("Check your username and password.")
        case 409: throw AccountError("That username is unavailable. Choose another or sign in.")
        default: throw VaaniBetaError.service(status: http.statusCode, message: "")
        }
        let reply = try JSONDecoder().decode(SessionReply.self, from: data)
        try KeychainStore.save(reply.accessToken, service: "Vaani Cloud", account: baseURL.absoluteString)
        return Date().addingTimeInterval(reply.expiresIn)
    }

    func usage(endpoint: String) async throws -> Usage {
        guard let baseURL = Self.normalizedURL(endpoint), let token = Self.accessToken(endpoint: endpoint) else {
            throw VaaniBetaError.missingSession
        }
        var request = URLRequest(url: baseURL.appending(path: "v1/usage"))
        request.timeoutInterval = 20
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        let (data, response) = try await URLSession.shared.data(for: request, delegate: RejectRedirects())
        guard let http = response as? HTTPURLResponse else { throw VaaniBetaError.invalidResponse }
        guard http.statusCode == 200 else { throw VaaniBetaError.service(status: http.statusCode, message: "") }
        return try JSONDecoder().decode(Usage.self, from: data)
    }

    static func accessToken(endpoint: String) -> String? {
        guard let url = normalizedURL(endpoint) else { return nil }
        return KeychainStore.read(service: "Vaani Cloud", account: url.absoluteString)
    }

    static func signOut(endpoint: String) {
        guard let url = normalizedURL(endpoint) else { return }
        KeychainStore.delete(service: "Vaani Cloud", account: url.absoluteString)
    }

    func transcribe(audioAt url: URL, outputMode: OutputMode, endpoint: String) async throws -> Transcript {
        guard let baseURL = Self.normalizedURL(endpoint) else { throw VaaniBetaError.missingConfiguration }
        guard let token = Self.accessToken(endpoint: endpoint) else { throw VaaniBetaError.missingSession }
        let wavURL = url.deletingPathExtension().appendingPathExtension("vaani-beta.wav")
        try LocalAudioConverter.convertToWAV(from: url, to: wavURL)
        defer { try? FileManager.default.removeItem(at: wavURL) }
        let boundary = "Vaani-\(UUID().uuidString)"
        var payload = Data()
        func append(_ string: String) { payload.append(Data(string.utf8)) }
        append("--\(boundary)\r\nContent-Disposition: form-data; name=\"file\"; filename=\"recording.wav\"\r\nContent-Type: audio/wav\r\n\r\n")
        payload.append(try Data(contentsOf: wavURL))
        append("\r\n--\(boundary)--\r\n")
        var request = URLRequest(url: baseURL.appending(path: "v1/transcriptions").appending(queryItems: [URLQueryItem(name: "mode", value: modeValue(outputMode))]))
        request.httpMethod = "POST"
        request.timeoutInterval = 50
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        request.setValue("multipart/form-data; boundary=\(boundary)", forHTTPHeaderField: "Content-Type")
        let (data, response) = try await URLSession.shared.upload(for: request, from: payload)
        guard let http = response as? HTTPURLResponse else { throw VaaniBetaError.invalidResponse }
        guard (200..<300).contains(http.statusCode) else { throw VaaniBetaError.service(status: http.statusCode, message: String(data: data, encoding: .utf8) ?? "") }
        let reply = try JSONDecoder().decode(Reply.self, from: data)
        guard !reply.transcript.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { throw VaaniBetaError.invalidResponse }
        return Transcript(text: reply.transcript, language: outputMode.whisperLanguage)
    }

    static func normalizedURL(_ raw: String) -> URL? {
        guard var url = URLComponents(string: raw.trimmingCharacters(in: .whitespacesAndNewlines)),
              url.scheme?.lowercased() == "https", let host = url.host, !host.isEmpty,
              url.user == nil, url.password == nil, url.query == nil, url.fragment == nil else { return nil }
        url.scheme = "https"
        url.host = host.lowercased()
        if url.port == 443 { url.port = nil }
        if url.path == "/" { url.path = "" }
        return url.url
    }
    private func modeValue(_ mode: OutputMode) -> String {
        switch mode { case .gujarati: return "gujarati"; case .gujlish: return "gujlish"; case .hindi: return "hindi"; case .hinglish: return "hinglish"; case .english: return "english" }
    }
}


private struct AccountError: LocalizedError {
    let message: String
    init(_ message: String) { self.message = message }
    var errorDescription: String? { message }
}

private final class RejectRedirects: NSObject, URLSessionTaskDelegate {
    func urlSession(_ session: URLSession, task: URLSessionTask,
                    willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest, completionHandler: @escaping @Sendable (URLRequest?) -> Void) {
        completionHandler(nil)
    }
}
