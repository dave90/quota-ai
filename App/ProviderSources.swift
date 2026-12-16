import CryptoKit
import Foundation

enum RefreshTrigger: Sendable {
    case automatic, manual
}

enum RefreshResult: Sendable {
    enum Origin: Sendable {
        case live, cached, fallback(ProviderRefreshLog.Failure)
    }

    case reading([QuotaWindow], Date, owner: String?, origin: Origin = .live)
    case awaitingReading(owner: String?)
    case signIn
    case failed(ProviderRefreshLog.Failure, owner: String? = nil)
}

extension QuotaProvider {
    func refresh(trigger: RefreshTrigger = .automatic) async -> RefreshResult {
        await withCheckedContinuation { continuation in
            DispatchQueue.global(qos: .utility).async {
                let result = switch self {
                case .openAI: CodexSource.refresh()
                case .claude: ClaudeSource.refresh(trigger: trigger)
                }
                continuation.resume(returning: result)
            }
        }
    }
}

func accountFingerprint(_ fields: [String?]) -> String? {
    guard fields.contains(where: { $0?.isEmpty == false }),
          let bytes = try? JSONEncoder().encode(fields) else { return nil }
    return SHA256.hash(data: bytes).description
}

enum CodexSource {
    struct Limits: Decodable {
        struct Window: Decodable {
            var usedPercent: Double?
            var windowDurationMins: Int?
            var resetsAt: Double?
        }

        struct Bucket: Decodable {
            var limitId: String?
            var limitName: String?
            var primary: Window?
            var secondary: Window?
        }

        var rateLimits: Bucket?
        var rateLimitsByLimitId: [String: Bucket]?
        var accountId: String?

        func normalized() -> [QuotaWindow] {
            let buckets = rateLimitsByLimitId
                ?? rateLimits.map { [$0.limitId ?? "codex": $0] }
                ?? [:]
            return buckets.keys.sorted().flatMap { key -> [QuotaWindow] in
                guard let bucket = buckets[key] else { return [] }
                let name = bucket.limitName ?? (key == "codex" ? nil : key)
                return [("primary", bucket.primary), ("secondary", bucket.secondary)].compactMap { slot, window in
                    guard let window else { return nil }
                    let label = switch window.windowDurationMins {
                    case 300: "5-hour"
                    case 10_080: "Weekly"
                    case let minutes? where minutes > 0 && minutes.isMultiple(of: 1_440): "\(minutes / 1_440)-day"
                    case let minutes? where minutes > 0 && minutes.isMultiple(of: 60): "\(minutes / 60)-hour"
                    case let minutes? where minutes > 0: "\(minutes)-min"
                    default: slot == "primary" ? "Primary" : "Secondary"
                    }
                    return QuotaWindow.normalize(id: "\(key):\(slot)", label: label, bucketLabel: name,
                                                 used: window.usedPercent, reset: window.resetsAt)
                }
            }
        }
    }

    private struct AccountResponse: Decodable {
        struct Account: Decodable {
            var type: String
            var email: String?
            var planType: String?
            var workspaceName: String?
        }
        var account: Account?
    }

    private struct Response<Result: Decodable>: Decodable {
        var result: Result?
        var error: RPCError?
    }

    private struct ReplyHeader: Decodable {
        var method: String?
        var id: Int?

        enum CodingKeys: CodingKey { case method, id }

        init(from decoder: Decoder) throws {
            let values = try decoder.container(keyedBy: CodingKeys.self)
            method = try values.decodeIfPresent(String.self, forKey: .method)
            id = try? values.decode(Int.self, forKey: .id)
        }
    }

    private struct RPCError: Decodable, Error {
        let code: Int
        let message: String

        var needsSignIn: Bool {
            let text = message.lowercased()
            return code == 401 || text.contains("401 unauthorized") || text.contains("not logged in")
        }
    }

    private struct Initialized: Decodable {}
    private enum AccountTransition: Error { case changed, signIn }

    private struct AccountUpdate: Decodable {
        struct Details: Decodable {
            let authMode: String?
            let reason: String?

            private enum CodingKeys: CodingKey { case authMode, reason }

            init(from decoder: Decoder) throws {
                let values = try decoder.container(keyedBy: CodingKeys.self)
                authMode = try values.decode(String?.self, forKey: .authMode)
                reason = try values.decodeIfPresent(String.self, forKey: .reason)
            }
        }

        let params: Details
    }

    static func refresh(executable: URL? = LocalTool.executable("codex")) -> RefreshResult {
        guard let executable else { return .failed(.missingTool) }
        var owner: String?
        do {
            let server = try LocalTool(executable: executable, arguments: ["app-server", "--listen", "stdio://"], timeout: 12)
            let _: Initialized = try request(server, id: 1, method: "initialize", params: [
                "clientInfo": ["name": "quota_ai", "title": "Quota AI", "version": "1.0"]
            ])
            try server.send(["method": "initialized"])
            let account: AccountResponse = try request(server, id: 2, method: "account/read", params: ["refreshToken": false])
            guard let profile = account.account, profile.type == "chatgpt" else { return .signIn }
            if let email = profile.email {
                owner = accountFingerprint([email, profile.planType, profile.workspaceName])
            }
            let limits: Limits = try request(server, id: 3, method: "account/rateLimits/read",
                                             invalidateOnAccountUpdate: true)
            guard limits.rateLimits != nil || limits.rateLimitsByLimitId != nil else {
                throw LocalToolError.malformedResponse
            }
            owner = owner ?? accountFingerprint([limits.accountId])
            return .reading(limits.normalized(), Date(), owner: owner)
        } catch AccountTransition.changed {
            return .awaitingReading(owner: nil)
        } catch AccountTransition.signIn {
            return .signIn
        } catch let error as RPCError where error.needsSignIn {
            return .signIn
        } catch {
            return .failed(ProviderRefreshLog.Failure(error), owner: owner)
        }
    }

    private static func request<Result: Decodable>(
        _ server: LocalTool, id: Int, method: String, params: [String: Any]? = nil,
        invalidateOnAccountUpdate: Bool = false
    ) throws -> Result {
        var message: [String: Any] = ["id": id, "method": method]
        message["params"] = params
        try server.send(message)
        let decoder = JSONDecoder()
        while true {
            let line = try server.readLine()
            // Notifications and server requests may arrive ahead of the reply.
            let header = try decoder.decode(ReplyHeader.self, from: line)
            if header.method == "account/chatgptAuthTokens/refresh" { throw AccountTransition.signIn }
            if invalidateOnAccountUpdate, header.method == "account/updated" {
                guard let update = try? decoder.decode(AccountUpdate.self, from: line).params else {
                    throw AccountTransition.changed
                }
                guard update.authMode == "chatgpt" || update.authMode == "chatgptAuthTokens" else {
                    throw AccountTransition.signIn
                }
                // Initial routing discovery preserves the authenticated owner.
                guard update.reason == "workspaceRoutingReady" else { throw AccountTransition.changed }
            }
            guard header.method == nil, header.id == id else { continue }
            let response = try decoder.decode(Response<Result>.self, from: line)
            if let error = response.error { throw error }
            guard let result = response.result else {
                throw LocalToolError.malformedResponse
            }
            return result
        }
    }
}
