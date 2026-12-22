import Foundation

// MARK: - Errors

struct DSHAPIErrorInfo: Decodable, Error, LocalizedError {
    let code: String?
    let message: String?
    var errorDescription: String? { message ?? code ?? "DSH 请求失败" }
}

struct DSHErrorEnvelope: Decodable { let error: DSHAPIErrorInfo? }

// MARK: - Home

struct DSHHome: Decodable {
    let workspaces: [DSHWorkspace]
    let ungrouped: [DSHSession]?
    let total: Int?
}

struct DSHWorkspace: Decodable, Identifiable, Hashable {
    let id: String
    let title: String
    let path: String?
    let sessions: [DSHSession]
}

struct DSHSession: Decodable, Identifiable, Hashable {
    let id: String
    let title: String
    let updatedAt: Double
    let running: Bool
    let blank: Bool?
    let cwd: String?
    let pinned: Bool?

    var effectiveTitle: String {
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? "未命名会话" : trimmed
    }
}

// MARK: - Chat events

struct DSHTurnReason: Decodable, Hashable {
    let kind: String?
    let message: String?
    let cause: String?
}

enum DSHReasonValue: Decodable {
    case text(String)
    case turn(DSHTurnReason)
    case other

    init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        if let value = try? container.decode(String.self) {
            self = .text(value)
        } else if let value = try? container.decode(DSHTurnReason.self) {
            self = .turn(value)
        } else {
            self = .other
        }
    }

    var text: String? {
        if case .text(let value) = self { return value }
        return nil
    }

    var turn: DSHTurnReason? {
        if case .turn(let value) = self { return value }
        return nil
    }
}

struct DSHAttachment: Codable, Hashable, Identifiable {
    let attachmentId: String
    let mediaType: String?
    let width: Int?
    let height: Int?
    let bytes: Int?
    let name: String?
    var id: String { attachmentId }
}

struct DSHContentBlock: Decodable, Hashable {
    let type: String
    let text: String?
    let attachment: DSHAttachment?
    let offloaded: Bool?
    let truncated: Bool?
}

struct DSHSessionHeader: Decodable, Hashable {
    let id: String?
    let version: Int?
    let createdAt: Double?
    let cwd: String?
}

struct DSHLiveSnapshot: Decodable, Hashable {
    let attemptId: String?
    let text: String?
    let reasoning: String?
}

struct DSHServerErrorEvent: Decodable, Hashable {
    let code: String?
    let message: String?
}

struct DSHQuestionOption: Decodable, Hashable, Identifiable {
    let label: String
    let description: String?
    var id: String { label }
}

struct DSHQuestionIntent: Decodable, Hashable {
    let kind: String?
    let approve: String?
    let reject: String?
}

struct DSHQuestion: Decodable, Hashable, Identifiable {
    let id: String
    let question: String?
    let detail: String?
    let header: String?
    let options: [DSHQuestionOption]?
    let multiSelect: Bool?
    let intent: DSHQuestionIntent?
}

struct DSHChatEvent: Decodable {
    let type: String
    let sessionSeq: Int?
    let time: Double?
    let seq: Int?
    let messageId: String?
    let requestId: String?
    let content: [DSHContentBlock]?
    let callId: String?
    let name: String?
    let arguments: String?
    let preview: String?
    let argumentsTruncated: Bool?
    let isError: Bool?
    let errorMessage: String?
    let turn: Int?
    let reason: DSHReasonValue?
    let running: Bool?
    let active: Bool?
    let queueCount: Int?
    let attemptId: String?
    let text: String?
    let reasoning: String?
    let id: String?
    let kind: String?
    let sessionId: String?
    let toolName: String?
    let displayReason: String?
    let questions: [DSHQuestion]?
    let header: DSHSessionHeader?
    let title: String?
    let cursor: Int?
    let hasMore: Bool?
    let events: [DSHChatEvent]?
    let live: DSHLiveSnapshot?
    let error: DSHServerErrorEvent?
    let outcome: String?
    let truncated: Bool?
    let interrupted: Bool?
}

struct DSHInteraction: Identifiable, Hashable {
    let id: String
    let kind: String
    let toolName: String?
    let reason: String?
    let questions: [DSHQuestion]
    let sessionId: String?

    var isApproval: Bool { kind == "approval" }
}

extension DSHChatEvent {
    func interactionValue() -> DSHInteraction? {
        guard type == "interaction" else { return nil }
        guard let id, let kind else { return nil }
        let reasonText = displayReason ?? reason?.text
        return DSHInteraction(id: id, kind: kind, toolName: toolName, reason: reasonText, questions: questions ?? [], sessionId: sessionId)
    }
}

// MARK: - API responses

struct DSHTokenResponse: Decodable {
    let ok: Bool?
    let token: String?
    let expiresAt: Double?
}

struct DSHOpenResponse: Decodable {
    let ok: Bool?
    let subscriptionId: String?
    let state: String?
}

struct DSHPollResponse: Decodable {
    let ok: Bool?
    let events: [DSHChatEvent]?
    let after: Int?
    let state: String?
    let sessionId: String?
}

struct DSHPageResponse: Decodable {
    let ok: Bool?
    let events: [DSHChatEvent]?
    let hasMore: Bool?
}

struct DSHCreateResponse: Decodable {
    let ok: Bool?
    let sessionId: String?
}

struct DSHOKResponse: Decodable { let ok: Bool? }

struct DSHAttachmentResponse: Decodable {
    let ok: Bool?
    let attachment: DSHAttachment?
    let data: String?
}

struct DSHFullEventResponse: Decodable {
    let ok: Bool?
    let event: DSHChatEvent?
}

struct DSHModelSelection: Codable, Hashable {
    let provider: String?
    let model: String?
    let reasoningEffort: String?
}

struct DSHModelCurrent: Decodable {
    let lastUsed: DSHModelSelection?
    let next: DSHModelSelection?
}

struct DSHModelEffort: Decodable, Hashable, Identifiable {
    let id: String
    let name: String?
}

struct DSHModelReasoning: Decodable, Hashable {
    let efforts: [DSHModelEffort]?
}

struct DSHModelInfo: Decodable, Hashable, Identifiable {
    let id: String
    let name: String?
    let reasoning: DSHModelReasoning?
}

struct DSHModelGroup: Decodable, Identifiable {
    let id: String
    let name: String?
    let models: [DSHModelInfo]?
}

struct DSHModelCatalog: Decodable {
    let defaultSelection: DSHModelSelection?
    let routableProviders: [String]?
    let groups: [DSHModelGroup]?

    enum CodingKeys: String, CodingKey {
        case defaultSelection = "default"
        case routableProviders
        case groups
    }
}

struct DSHModelsResponse: Decodable {
    let ok: Bool?
    let catalog: DSHModelCatalog?
    let current: DSHModelCurrent?
}

struct DSHSearchItem: Decodable, Hashable {
    let id: String?
    let title: String?
    let sessionId: String?
    let updatedAt: Double?
}

struct DSHSearchResponse: Decodable {
    let ok: Bool?
    let items: [DSHSearchItem]?
    let hasMore: Bool?
}

struct DSHOutgoingImage: Encodable {
    let name: String?
    let mediaType: String
    let data: String
}

struct DSHAnswerRequest: Encodable {
    let id: String
    let selected: [String]
    let custom: String?
}

struct DSHPageWindow {
    static let maxMessages = 12
    static let turnWindow = 3
}
