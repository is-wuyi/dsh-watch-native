import Foundation
import Security

enum DSHConfig {
    static let defaultServerURL = URL(string: "https://193.134.209.37:3082")!
    static let keychainService = "com.wuyi.dshwatch"
    static let serverURLKey = "serverURL"
    static let tokenKey = "appToken"
    static let tokenExpiryKey = "appTokenExpiresAt"

    static func normalizedServerURL(from text: String) -> URL? {
        var value = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !value.isEmpty else { return nil }
        if !value.contains("://") { value = "https://" + value }
        guard let url = URL(string: value), let host = url.host, !host.isEmpty else { return nil }
        guard let scheme = url.scheme?.lowercased(), scheme == "https" || scheme == "http" else { return nil }
        return url
    }
}

struct DSHTokenInfo {
    let token: String
    let expiresAt: Double?
}

enum DSHClientError: LocalizedError {
    case invalidURL
    case network(String)
    case server(status: Int, message: String)
    case decoding(String)
    case missingToken
    case missingAttachment
    case unauthorized

    var errorDescription: String? {
        switch self {
        case .invalidURL: return "服务器地址无效"
        case .network(let message): return "网络错误：\(message)"
        case .server(let status, let message):
            if !message.isEmpty { return message }
            if status == 401 { return "登录已失效，请重新登录" }
            return "服务器错误（\(status)）"
        case .decoding(let message): return "响应解析失败：\(message)"
        case .missingToken: return "服务器未返回登录凭据"
        case .missingAttachment: return "图片数据为空"
        case .unauthorized: return "登录已失效，请重新登录"
        }
    }
}

final class DSHPinnedTLSSessionDelegate: NSObject, URLSessionDelegate {
    private let pinnedCertificate: Data

    init(pinnedCertificate: Data) {
        self.pinnedCertificate = pinnedCertificate
    }

    func urlSession(_ session: URLSession, didReceive challenge: URLAuthenticationChallenge, completionHandler: @escaping (URLSession.AuthChallengeDisposition, URLCredential?) -> Void) {
        guard challenge.protectionSpace.authenticationMethod == NSURLAuthenticationMethodServerTrust,
              let trust = challenge.protectionSpace.serverTrust,
              let chain = SecTrustCopyCertificateChain(trust) as? [SecCertificate],
              let leaf = chain.first else {
            completionHandler(.performDefaultHandling, nil)
            return
        }
        let leafData = SecCertificateCopyData(leaf) as Data
        guard leafData == pinnedCertificate else {
            completionHandler(.cancelAuthenticationChallenge, nil)
            return
        }
        completionHandler(.useCredential, URLCredential(trust: trust))
    }
}

final class DSHClient {
    let baseURL: URL
    let token: String

    private static let sharedSession: URLSession = {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = 30
        configuration.timeoutIntervalForResource = 3600
        configuration.httpShouldSetCookies = false
        configuration.httpCookieAcceptPolicy = .never
        configuration.requestCachePolicy = .reloadIgnoringLocalCacheData
        configuration.urlCache = nil
        if let url = Bundle.main.url(forResource: "server", withExtension: "cer"),
           let certificate = try? Data(contentsOf: url) {
            let delegate = DSHPinnedTLSSessionDelegate(pinnedCertificate: certificate)
            return URLSession(configuration: configuration, delegate: delegate, delegateQueue: nil)
        }
        return URLSession(configuration: configuration)
    }()

    init(baseURL: URL, token: String) {
        self.baseURL = baseURL
        self.token = token
    }

    static func login(serverURL: URL, password: String) async throws -> DSHTokenInfo {
        let client = DSHClient(baseURL: serverURL, token: "")
        let response: DSHTokenResponse = try await client.send("POST", "/__dsh_app_login", body: ["password": password], requiresAuth: false)
        guard let token = response.token, !token.isEmpty else { throw DSHClientError.missingToken }
        return DSHTokenInfo(token: token, expiresAt: response.expiresAt)
    }

    func home() async throws -> DSHHome {
        try await send("GET", "/api/home")
    }

    func status(sessionId: String) async throws -> DSHSessionStatus {
        let response: DSHStatusResponse = try await send("POST", "/api/state", body: ["sessionId": sessionId], timeout: 8)
        return response.state
    }

    func watchWork(sessionID: String, tree: String?) async throws -> WatchWorkData {
        var body: [String: Any] = ["op": "read", "sessionId": sessionID]
        if let tree { body["treeId"] = tree }
        let result: WatchWorkResponse = try await send("POST", "/api/plugins/work/v1", body: body, timeout: 12)
        guard result.ok, let work = result.work, work.sessionId == sessionID else {
            throw DSHClientError.decoding("无法核对会话")
        }
        return work
    }

    func queueSnapshot(sessionID: String) async throws -> WatchWorkData {
        let response: WatchQueueStatus = try await send("POST", "/api/state", body: ["sessionId": sessionID], timeout: 8)
        return response.readOnly(session: sessionID)
    }

    func applyWork(sessionID: String, change: WatchWorkChange) async throws -> WatchWorkResponse {
        let response: WatchWorkResponse = try await send("POST", "/api/plugins/work/v1",
                                                        body: change.body(sessionID: sessionID), timeout: 25)
        guard response.ok, response.outcome != nil else { throw DSHClientError.decoding("没有操作回执") }
        return response
    }

    func open(sessionId: String, watcherId: String) async throws -> DSHOpenResponse {
        try await send("POST", "/api/open", body: ["sessionId": sessionId, "watcherId": watcherId])
    }

    func poll(subscriptionId: String, after: Int) async throws -> DSHPollResponse {
        try await send("GET", "/api/poll", query: [URLQueryItem(name: "client", value: subscriptionId), URLQueryItem(name: "after", value: String(after))], timeout: 25)
    }

    func close(subscriptionId: String) async {
        let _: DSHOKResponse? = try? await send("POST", "/api/close", body: ["client": subscriptionId])
    }

    func createSession(workspaceId: String?) async throws -> DSHCreateResponse {
        var body: [String: Any] = [:]
        if let workspaceId, !workspaceId.isEmpty { body["workspaceId"] = workspaceId }
        return try await send("POST", "/api/create", body: body)
    }

    func prompt(sessionId: String, text: String, images: [DSHOutgoingImage], mode: DSHPromptMode, timeZone: String? = nil) async throws {
        var body: [String: Any] = ["sessionId": sessionId, "text": text, "mode": mode.rawValue]
        if let timeZone, !timeZone.isEmpty { body["timeZone"] = timeZone }
        if !images.isEmpty {
            body["images"] = images.map { image -> [String: Any] in
                var item: [String: Any] = ["mediaType": image.mediaType, "data": image.data]
                if let name = image.name { item["name"] = name }
                return item
            }
        }
        let receipt: DSHPromptReceipt = try await send("POST", "/api/prompt", body: body)
        guard receipt.confirmed else {
            throw DSHClientError.server(status: 200, message: "主机未确认接收，请先查看会话再重试。")
        }
    }

    func cancel(sessionId: String) async throws {
        let _: DSHOKResponse = try await send("POST", "/api/cancel", body: ["sessionId": sessionId])
    }

    func rename(sessionId: String, title: String) async throws {
        let _: DSHOKResponse = try await send("POST", "/api/rename", body: ["sessionId": sessionId, "title": title])
    }

    func archive(sessionId: String) async throws {
        let _: DSHOKResponse = try await send("POST", "/api/archive", body: ["sessionId": sessionId])
    }

    func page(sessionId: String, beforeSeq: Int?) async throws -> DSHPageResponse {
        var body: [String: Any] = ["sessionId": sessionId]
        if let beforeSeq { body["beforeSeq"] = beforeSeq }
        return try await send("POST", "/api/page", body: body)
    }

    func models(sessionId: String) async throws -> DSHModelsResponse {
        try await send("POST", "/api/models", body: ["sessionId": sessionId])
    }

    func selectModel(sessionId: String, provider: String, model: String, reasoningEffort: String?) async throws {
        var body: [String: Any] = ["sessionId": sessionId, "provider": provider, "model": model]
        if let reasoningEffort, !reasoningEffort.isEmpty { body["reasoningEffort"] = reasoningEffort }
        let _: DSHOKResponse = try await send("POST", "/api/select-model", body: body)
    }

    func submitApproval(id: String, outcome: String) async throws {
        let _: DSHOKResponse = try await send("POST", "/api/interaction", body: ["id": id, "outcome": outcome])
    }

    func submitQuestion(id: String, answers: [DSHAnswerRequest]) async throws {
        let payload = answers.map { answer -> [String: Any] in
            var item: [String: Any] = ["id": answer.id, "selected": answer.selected]
            if let custom = answer.custom, !custom.isEmpty { item["custom"] = custom }
            return item
        }
        let _: DSHOKResponse = try await send("POST", "/api/interaction", body: ["id": id, "answers": payload])
    }

    func cancelQuestion(id: String) async throws {
        let _: DSHOKResponse = try await send("POST", "/api/interaction", body: ["id": id, "cancel": true])
    }

    func attachmentData(sessionId: String, attachment: DSHAttachment) async throws -> (mediaType: String, data: Data) {
        let response: DSHAttachmentResponse = try await send("POST", "/api/attachment", body: ["sessionId": sessionId, "attachment": attachmentPayload(attachment)])
        guard let encoded = response.data, let data = Data(base64Encoded: encoded) else { throw DSHClientError.missingAttachment }
        return (response.attachment?.mediaType ?? attachment.mediaType ?? "image/png", data)
    }

    func fullEvent(sessionId: String, sessionSeq: Int) async throws -> DSHChatEvent? {
        let response: DSHFullEventResponse = try await send("POST", "/api/event-full", body: ["sessionId": sessionId, "sessionSeq": sessionSeq])
        return response.event
    }

    func search(query: String) async throws -> DSHSearchResponse {
        try await send("POST", "/api/search", body: ["query": query])
    }

    func speechTranscribe(audioBase64: String, language: String? = nil) async throws -> DSHSpeechTranscriptionResponse {
        var body: [String: Any] = ["audioBase64": audioBase64]
        if let language, !language.isEmpty { body["language"] = language }
        return try await send("POST", "/api/speech/transcribe", body: body, timeout: 150)
    }

    func cotState() async throws -> DSHCOTStateResponse {
        try await send("GET", "/api/plugins/cot/state", timeout: 30)
    }

    func cotTranslate(text: String, targetLanguage: String? = nil) async throws -> DSHCOTTranslationResponse {
        var body: [String: Any] = ["text": text]
        if let targetLanguage, !targetLanguage.isEmpty { body["targetLanguage"] = targetLanguage }
        return try await send("POST", "/api/plugins/cot/translate", body: body, timeout: 90)
    }

    /// Streams translation deltas from the CoT plugin SSE endpoint. The callback receives the
    /// accumulated translation so far. The returned response carries the final text.
    func cotTranslateStream(
        text: String,
        targetLanguage: String? = nil,
        onDelta: @escaping @MainActor (String) -> Void
    ) async throws -> DSHCOTTranslationResponse {
        let url = try makeURL(path: "/api/plugins/cot/translate/stream", query: [])
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.timeoutInterval = 120
        request.setValue("text/event-stream", forHTTPHeaderField: "Accept")
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        var body: [String: Any] = ["text": text]
        if let targetLanguage, !targetLanguage.isEmpty { body["targetLanguage"] = targetLanguage }
        request.httpBody = try JSONSerialization.data(withJSONObject: body, options: [])

        let bytes: URLSession.AsyncBytes
        let response: URLResponse
        do {
            (bytes, response) = try await Self.sharedSession.bytes(for: request)
        } catch is CancellationError {
            throw CancellationError()
        } catch let error as URLError where error.code == .cancelled {
            throw CancellationError()
        } catch {
            throw DSHClientError.network(error.localizedDescription)
        }
        guard let http = response as? HTTPURLResponse else {
            throw DSHClientError.network("无效的服务器响应")
        }
        let contentType = (http.value(forHTTPHeaderField: "Content-Type") ?? "").lowercased()
        let isEventStream = contentType.contains("text/event-stream")

        func collectLines() async throws -> Data {
            var data = Data()
            do {
                for try await rawLine in bytes.lines {
                    let line = rawLine.hasSuffix("\r") ? String(rawLine.dropLast()) : rawLine
                    if !data.isEmpty { data.append(0x0A) }
                    data.append(contentsOf: line.utf8)
                }
            } catch is CancellationError {
                throw CancellationError()
            } catch let error as URLError where error.code == .cancelled {
                throw CancellationError()
            } catch {
                throw DSHClientError.network(error.localizedDescription)
            }
            return data
        }

        if !(200..<300).contains(http.statusCode) {
            let data = try await collectLines()
            throw serverError(status: http.statusCode, data: data)
        }
        if !isEventStream {
            let data = try await collectLines()
            do {
                let decoded = try JSONDecoder().decode(DSHCOTTranslationResponse.self, from: data)
                if decoded.disabled != true, let translated = decoded.text, !translated.isEmpty {
                    await onDelta(translated)
                }
                return decoded
            } catch {
                throw DSHClientError.decoding(error.localizedDescription)
            }
        }

        var eventName = "message"
        var dataLines: [String] = []
        var accumulated = ""
        var finalResponse: DSHCOTTranslationResponse?

        func dispatchFrame() async throws {
            let currentEvent = eventName
            let payload = dataLines.joined(separator: "\n")
            eventName = "message"
            dataLines.removeAll(keepingCapacity: true)
            guard !payload.isEmpty else { return }
            let payloadData = Data(payload.utf8)
            switch currentEvent {
            case "delta":
                if let delta = try? JSONDecoder().decode(DSHCOTStreamDelta.self, from: payloadData),
                   let chunk = delta.text, !chunk.isEmpty {
                    accumulated += chunk
                    await onDelta(accumulated)
                }
            case "done":
                finalResponse = try? JSONDecoder().decode(DSHCOTTranslationResponse.self, from: payloadData)
            case "error":
                let failure = try? JSONDecoder().decode(DSHCOTStreamError.self, from: payloadData)
                throw DSHClientError.server(status: 500, message: failure?.error ?? failure?.errorCode ?? "翻译失败")
            default:
                break
            }
        }

        do {
            for try await rawLine in bytes.lines {
                let line = rawLine.hasSuffix("\r") ? String(rawLine.dropLast()) : rawLine
                if line.isEmpty {
                    try await dispatchFrame()
                    continue
                }
                if line.hasPrefix(":") { continue }
                if line.hasPrefix("event:") {
                    eventName = String(line.dropFirst(6)).trimmingCharacters(in: .whitespaces)
                } else if line.hasPrefix("data:") {
                    var value = String(line.dropFirst(5))
                    if value.hasPrefix(" ") { value.removeFirst() }
                    dataLines.append(value)
                }
            }
            try await dispatchFrame()
        } catch is CancellationError {
            throw CancellationError()
        } catch let error as DSHClientError {
            throw error
        } catch let error as URLError where error.code == .cancelled {
            throw CancellationError()
        } catch {
            throw DSHClientError.network(error.localizedDescription)
        }

        if let finalResponse {
            if let translated = finalResponse.text, !translated.isEmpty { return finalResponse }
            if !accumulated.isEmpty {
                return DSHCOTTranslationResponse(ok: true, text: accumulated, cached: finalResponse.cached, disabled: nil)
            }
            throw DSHClientError.decoding("翻译结果为空")
        }
        if !accumulated.isEmpty {
            return DSHCOTTranslationResponse(ok: true, text: accumulated, cached: false, disabled: nil)
        }
        throw DSHClientError.network("翻译流意外结束")
    }

    private func serverError(status: Int, data: Data) -> DSHClientError {
        if let envelope = try? JSONDecoder().decode(DSHErrorEnvelope.self, from: data),
           let apiError = envelope.error {
            if status == 401 { return .unauthorized }
            return .server(status: status, message: apiError.message ?? apiError.code ?? "请求失败")
        }
        let text = String(data: data, encoding: .utf8) ?? ""
        if status == 401 { return .unauthorized }
        return .server(status: status, message: String(text.prefix(240)))
    }

    func agentTeamsWatch(sessionId: String? = nil) async throws -> DSHAgentTeamsResponse {
        var query: [URLQueryItem] = []
        if let sessionId, !sessionId.isEmpty { query.append(URLQueryItem(name: "session", value: sessionId)) }
        return try await send("GET", "/api/plugins/agent-teams/watch", query: query, timeout: 35)
    }

    func agentTeamsAction(_ action: String, body: [String: Any]) async throws -> DSHOKResponse {
        try await send("POST", "/api/plugins/agent-teams/\(action)", body: body, timeout: 35)
    }

    private func attachmentPayload(_ attachment: DSHAttachment) -> [String: Any] {
        var payload: [String: Any] = ["attachmentId": attachment.attachmentId]
        if let mediaType = attachment.mediaType { payload["mediaType"] = mediaType }
        if let width = attachment.width { payload["width"] = width }
        if let height = attachment.height { payload["height"] = height }
        if let bytes = attachment.bytes { payload["bytes"] = bytes }
        if let name = attachment.name { payload["name"] = name }
        return payload
    }

    private func makeURL(path: String, query: [URLQueryItem]) throws -> URL {
        guard var components = URLComponents(url: baseURL, resolvingAgainstBaseURL: false) else { throw DSHClientError.invalidURL }
        var basePath = components.path
        if basePath.hasSuffix("/") { basePath.removeLast() }
        if !path.hasPrefix("/") { basePath += "/" }
        components.path = basePath + path
        if !query.isEmpty { components.queryItems = query }
        guard let url = components.url else { throw DSHClientError.invalidURL }
        return url
    }

    private func send<T: Decodable>(_ method: String, _ path: String, query: [URLQueryItem] = [], body: [String: Any]? = nil, requiresAuth: Bool = true, timeout: TimeInterval = 30) async throws -> T {
        let url = try makeURL(path: path, query: query)
        var request = URLRequest(url: url)
        request.httpMethod = method
        request.timeoutInterval = timeout
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        if requiresAuth { request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization") }
        if let body {
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.httpBody = try JSONSerialization.data(withJSONObject: body, options: [])
        }

        let data: Data
        let response: URLResponse
        do {
            #if WATCH_LAYOUT_SAMPLE
            // Exercise the same request and response codecs without a network
            // round trip or a URLProtocol upload stream in the simulator.
            (data, response) = try WatchSampleTransport.reply(to: request)
            #else
            (data, response) = try await Self.sharedSession.data(for: request)
            #endif
        } catch is CancellationError {
            throw CancellationError()
        } catch let error as URLError where error.code == .cancelled {
            throw CancellationError()
        } catch {
            throw DSHClientError.network(error.localizedDescription)
        }

        guard let http = response as? HTTPURLResponse else { throw DSHClientError.network("无效的服务器响应") }
        guard (200..<300).contains(http.statusCode) else {
            if let envelope = try? JSONDecoder().decode(DSHErrorEnvelope.self, from: data),
               let apiError = envelope.error {
                if http.statusCode == 401 && requiresAuth { throw DSHClientError.unauthorized }
                throw DSHClientError.server(status: http.statusCode, message: apiError.message ?? apiError.code ?? "请求失败")
            }
            let text = String(data: data, encoding: .utf8) ?? ""
            if http.statusCode == 401 { throw requiresAuth ? DSHClientError.unauthorized : DSHClientError.server(status: 401, message: text.isEmpty ? "密码不正确" : String(text.prefix(240))) }
            throw DSHClientError.server(status: http.statusCode, message: String(text.prefix(240)))
        }
        do {
            return try JSONDecoder().decode(T.self, from: data)
        } catch {
            throw DSHClientError.decoding(error.localizedDescription)
        }
    }
}
