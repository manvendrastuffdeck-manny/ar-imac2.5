import Foundation

// OpenRouter image generation & cost-tracking client for Microsoft MAI-Image 2.7 / 2.7 Flash.
// No API keys are stored here; read keys at runtime from TryOnSecrets.plist or Keychain/env.

public enum MAIModel: String, CaseIterable, Codable, Sendable {
    case mai27 = "microsoft/mai-image-2.7"
    case mai27Flash = "microsoft/mai-image-2.7-flash"

    public var displayName: String {
        switch self {
        case .mai27: return "MAI-Image 2.7"
        case .mai27Flash: return "MAI-Image 2.7 Flash"
        }
    }

    public var maxInputReferences: Int { 5 }

    /// Direct Microsoft Foundry rack rate per generated image (USD) before enterprise discount.
    public var directMicrosoftRackCostUSD: Double {
        switch self {
        case .mai27: return 0.035
        case .mai27Flash: return 0.010
        }
    }
}

/// The aspect ratios MAI-Image 2.7 / 2.7 Flash accept on OpenRouter (`GET /api/v1/images/models/microsoft/mai-image-2.7/endpoints`,
/// 14 Dec 2026). There is no pixel size: a 2:3 picture comes back 768 x 1152, a 9:16 one 768 x 1365.
public enum MAIAspect {
    public static let supported: [(ratio: String, value: Double)] = [
        ("1:1", 1), ("4:3", 4.0 / 3), ("3:4", 3.0 / 4), ("16:9", 16.0 / 9), ("9:16", 9.0 / 16), ("3:2", 1.5), ("2:3", 2.0 / 3),
    ]

    /// The supported ratio nearest to `width x height`, so the picture fills the app's slide with the least crop.
    /// PP2-PHONE 1152 x 2048 -> "9:16"; PP1 Try On 1024 x 1280 (4:5, not offered) -> "3:4"; PP1 Style 1024 x 1536 -> "2:3".
    public static func closest(width: Int, height: Int) -> String {
        guard width > 0, height > 0 else { return "9:16" }
        let target = log(Double(width) / Double(height))
        return supported.min { abs(log($0.value) - target) < abs(log($1.value) - target) }!.ratio
    }
}

public struct TryOnUsage: Codable, Sendable {
    public let timestamp: String
    public let backend: String
    public let model: String
    public let generationID: String
    public let pid: String?
    public let pose: String?
    public let userTag: String?
    public let promptTokens: Int?
    public let completionTokens: Int?
    public let totalTokens: Int?
    public let costUSD: Double?
    public let upstreamInferenceCostUSD: Double?
    public let promptCostUSD: Double?
    public let completionCostUSD: Double?

    public init(
        timestamp: String = ISO8601DateFormatter().string(from: Date()),
        backend: String,
        model: String,
        generationID: String,
        pid: String? = nil,
        pose: String? = nil,
        userTag: String? = nil,
        promptTokens: Int? = nil,
        completionTokens: Int? = nil,
        totalTokens: Int? = nil,
        costUSD: Double? = nil,
        upstreamInferenceCostUSD: Double? = nil,
        promptCostUSD: Double? = nil,
        completionCostUSD: Double? = nil
    ) {
        self.timestamp = timestamp
        self.backend = backend
        self.model = model
        self.generationID = generationID
        self.pid = pid
        self.pose = pose
        self.userTag = userTag
        self.promptTokens = promptTokens
        self.completionTokens = completionTokens
        self.totalTokens = totalTokens
        self.costUSD = costUSD
        self.upstreamInferenceCostUSD = upstreamInferenceCostUSD
        self.promptCostUSD = promptCostUSD
        self.completionCostUSD = completionCostUSD
    }
}

public struct OpenRouterKeyUsage: Codable, Sendable {
    public let label: String?
    public let usage: Double?
    public let usageDaily: Double?
    public let usageWeekly: Double?
    public let usageMonthly: Double?
    public let limit: Double?
    public let limitRemaining: Double?

    enum CodingKeys: String, CodingKey {
        case label
        case usage
        case usageDaily = "usage_daily"
        case usageWeekly = "usage_weekly"
        case usageMonthly = "usage_monthly"
        case limit
        case limitRemaining = "limit_remaining"
    }
}

public struct OpenRouterGenerationRecord: Codable, Sendable {
    public let id: String
    public let model: String?
    public let totalCost: Double?
    public let upstreamInferenceCost: Double?
    public let tokensPrompt: Int?
    public let tokensCompletion: Int?
    public let nativeTokensPrompt: Int?
    public let nativeTokensCompletion: Int?
    public let latency: Double?
    public let generationTime: Double?

    enum CodingKeys: String, CodingKey {
        case id
        case model
        case totalCost = "total_cost"
        case upstreamInferenceCost = "upstream_inference_cost"
        case tokensPrompt = "tokens_prompt"
        case tokensCompletion = "tokens_completion"
        case nativeTokensPrompt = "native_tokens_prompt"
        case nativeTokensCompletion = "native_tokens_completion"
        case latency
        case generationTime = "generation_time"
    }
}

public struct OpenRouterActivityEntry: Codable, Sendable {
    public let date: String?
    public let model: String?
    public let modelPermaslug: String?
    public let endpointId: String?
    public let providerName: String?
    public let usage: Double?
    public let byokUsageInference: Double?
    public let requests: Int?
    public let promptTokens: Int?
    public let completionTokens: Int?
    public let reasoningTokens: Int?

    enum CodingKeys: String, CodingKey {
        case date
        case model
        case modelPermaslug = "model_permaslug"
        case endpointId = "endpoint_id"
        case providerName = "provider_name"
        case usage
        case byokUsageInference = "byok_usage_inference"
        case requests
        case promptTokens = "prompt_tokens"
        case completionTokens = "completion_tokens"
        case reasoningTokens = "reasoning_tokens"
    }
}

public struct OpenRouterClient: Sendable {
    public static let imagesURL = URL(string: "https://openrouter.ai/api/v1/images")!
    public static let chatURL = URL(string: "https://openrouter.ai/api/v1/chat/completions")!
    public static let generationURL = URL(string: "https://openrouter.ai/api/v1/generation")!
    public static let keyURL = URL(string: "https://openrouter.ai/api/v1/key")!
    public static let activityURL = URL(string: "https://openrouter.ai/api/v1/activity")!

    private let key: String
    private let referer: String
    private let appTitle: String
    private let session: URLSession

    public init(
        key: String,
        referer: String = "https://lenskart.com",
        appTitle: String = "LK2-AR-TryOn"
    ) {
        self.key = key.trimmingCharacters(in: .whitespacesAndNewlines)
        self.referer = referer
        self.appTitle = appTitle
        let cfg = URLSessionConfiguration.ephemeral
        cfg.timeoutIntervalForRequest = 300
        cfg.timeoutIntervalForResource = 300
        self.session = URLSession(configuration: cfg)
    }

    /// Calls `POST https://openrouter.ai/api/v1/images` and returns decoded image bytes,
    /// the OpenRouter `generationID` (usable with `/api/v1/generation?id=...`), and inline `TryOnUsage`.
    /// `aspectRatio` must be one of `MAIAspect.supported`; pass `MAIAspect.closest(width:height:)` of the slide size.
    public func edit(
        prompt: String,
        images: [String],
        model: MAIModel = .mai27,
        aspectRatio: String = "9:16",
        user: String? = nil,
        pid: String? = nil,
        pose: String? = nil
    ) async throws -> (imageData: Data, generationID: String, usage: TryOnUsage) {
        guard !key.isEmpty else { throw TryOnError.noKey }
        guard !images.isEmpty else {
            throw TryOnError("OpenRouterClient.edit requires at least 1 reference image.")
        }
        guard MAIAspect.supported.contains(where: { $0.ratio == aspectRatio }) else {
            throw TryOnError("\(model.displayName) does not accept aspect_ratio \(aspectRatio).")
        }
        guard images.count <= model.maxInputReferences else {
            throw TryOnError(
                "\(model.displayName) supports at most \(model.maxInputReferences) input_references per call (got \(images.count))."
            )
        }

        let refs: [[String: Any]] = images.map { raw in
            let urlValue: String
            if raw.hasPrefix("data:") || raw.hasPrefix("https://") || raw.hasPrefix("http://") {
                urlValue = raw
            } else {
                urlValue = "data:image/jpeg;base64,\(raw)"
            }
            return [
                "type": "image_url",
                "image_url": ["url": urlValue]
            ]
        }

        var body: [String: Any] = [
            "model": model.rawValue,
            "prompt": prompt,
            "aspect_ratio": aspectRatio,
            "n": 1,
            "response_format": "b64_json",
            "input_references": refs
        ]
        if let user, !user.isEmpty {
            body["user"] = user
        }

        let payload = try JSONSerialization.data(withJSONObject: body)
        let (data, http) = try await sendWithRetry(url: Self.imagesURL, method: "POST", body: payload, bearer: key)
        let decoded = try JSONDecoder().decode(ImagesResponse.self, from: data)

        guard let item = decoded.data.first else {
            throw TryOnError("OpenRouter returned an empty data array.")
        }

        let imageData: Data
        if let b64Raw = item.b64JSON, !b64Raw.isEmpty {
            imageData = try Self.decodeBase64Image(b64Raw)
        } else if let remoteURLString = item.url, let remoteURL = URL(string: remoteURLString) {
            let (fetched, urlResp) = try await session.data(from: remoteURL)
            guard let http = urlResp as? HTTPURLResponse, (200..<300).contains(http.statusCode) else {
                throw TryOnError("Failed downloading generated image from OpenRouter URL.")
            }
            imageData = fetched
        } else {
            throw TryOnError("OpenRouter returned neither b64_json nor image url.")
        }

        // The images endpoint sends the generation ID only in the `x-generation-id` header ("gen-img-..."):
        // the JSON body has `created`, `data` and `usage`, no `id` (checked live 14 Dec 2026).
        let generationID = http.value(forHTTPHeaderField: "x-generation-id") ?? decoded.id ?? ""
        let usage = TryOnUsage(
            backend: "openrouter",
            model: model.rawValue,
            generationID: generationID,
            pid: pid,
            pose: pose,
            userTag: user,
            promptTokens: decoded.usage?.promptTokens,
            completionTokens: decoded.usage?.completionTokens,
            totalTokens: decoded.usage?.totalTokens,
            costUSD: decoded.usage?.cost,
            upstreamInferenceCostUSD: decoded.usage?.costDetails?.upstreamInferenceCost,
            promptCostUSD: decoded.usage?.costDetails?.upstreamInferencePromptCost,
            completionCostUSD: decoded.usage?.costDetails?.upstreamInferenceCompletionsCost
        )

        return (imageData, generationID, usage)
    }

    /// Asks a vision model about one image through OpenRouter (`POST /api/v1/chat/completions`) and returns its text.
    /// The face read with only an OpenRouter key: same call shape as `OpenAIClient.vision`. `openai/gpt-4.1-mini`
    /// costs about $0.0005 per read; it may wrap the JSON in ``` fences, which `FaceAttributes.parse` already skips.
    public func vision(prompt: String, system: String, image: String, model: String = "openai/gpt-4.1-mini") async throws -> String {
        guard !key.isEmpty else { throw TryOnError.noKey }
        let body: [String: Any] = [
            "model": model,
            "temperature": 0,
            "max_tokens": 300,
            "messages": [
                ["role": "system", "content": system],
                ["role": "user", "content": [
                    ["type": "text", "text": prompt],
                    ["type": "image_url", "image_url": ["url": image, "detail": "low"]],
                ]],
            ],
        ]
        let payload = try JSONSerialization.data(withJSONObject: body)
        let (data, _) = try await sendWithRetry(url: Self.chatURL, method: "POST", body: payload, bearer: key)
        guard let j = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let msg = (j["choices"] as? [[String: Any]])?.first?["message"] as? [String: Any],
              let out = msg["content"] as? String else {
            throw TryOnError("OpenRouter vision returned no text.")
        }
        return out
    }

    /// Queries per-generation tokens, native tokens, latency, and cost (`GET /api/v1/generation?id=...`).
    public func fetchGeneration(id: String) async throws -> OpenRouterGenerationRecord {
        guard !key.isEmpty else { throw TryOnError.noKey }
        var comps = URLComponents(url: Self.generationURL, resolvingAgainstBaseURL: false)!
        comps.queryItems = [URLQueryItem(name: "id", value: id)]
        guard let url = comps.url else { throw TryOnError("Invalid generation ID.") }
        // Right after the picture the record is not indexed yet (HTTP 404 "Generation ... not found", 14 Dec 2026):
        // wait 3, 6, then 12 s. Better still, reconcile later from a background task or the backend.
        var wait: UInt64 = 3
        while true {
            do {
                let (data, _) = try await sendWithRetry(url: url, method: "GET", body: nil, bearer: key)
                return try JSONDecoder().decode(Envelope<OpenRouterGenerationRecord>.self, from: data).data
            } catch let e as TryOnError where e.message.contains("HTTP 404") && wait <= 12 {
                try await Task.sleep(nanoseconds: wait * 1_000_000_000)
                wait *= 2
            }
        }
    }

    /// Queries spend and remaining credit limit for the active inference API key (`GET /api/v1/key`).
    public func fetchKeyUsage() async throws -> OpenRouterKeyUsage {
        guard !key.isEmpty else { throw TryOnError.noKey }
        let (data, _) = try await sendWithRetry(url: Self.keyURL, method: "GET", body: nil, bearer: key)
        return try JSONDecoder().decode(Envelope<OpenRouterKeyUsage>.self, from: data).data
    }

    /// Master workspace/team activity endpoint (`GET /api/v1/activity`).
    /// IMPORTANT: Requires an OpenRouter Management Key. Call this from a backend service or admin
    /// script, NEVER ship a Management Key inside an iOS client binary.
    public static func fetchActivity(
        managementKey: String,
        date: String? = nil,
        session: URLSession = .shared
    ) async throws -> [OpenRouterActivityEntry] {
        let trimmed = managementKey.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { throw TryOnError("OpenRouter Management Key is empty.") }

        var comps = URLComponents(url: activityURL, resolvingAgainstBaseURL: false)!
        if let date, !date.isEmpty {
            comps.queryItems = [URLQueryItem(name: "date", value: date)]
        }
        guard let url = comps.url else { throw TryOnError("Invalid activity URL.") }

        var req = URLRequest(url: url)
        req.httpMethod = "GET"
        req.setValue("Bearer \(trimmed)", forHTTPHeaderField: "Authorization")

        let (data, resp) = try await session.data(for: req)
        guard let http = resp as? HTTPURLResponse else {
            throw TryOnError("OpenRouter activity request returned non-HTTP response.")
        }
        guard (200..<300).contains(http.statusCode) else {
            throw Self.mapHTTPError(statusCode: http.statusCode, data: data)
        }
        return try JSONDecoder().decode(Envelope<[OpenRouterActivityEntry]>.self, from: data).data
    }

    // MARK: - Internals

    private func sendWithRetry(
        url: URL,
        method: String,
        body: Data?,
        bearer: String
    ) async throws -> (Data, HTTPURLResponse) {
        var lastError: Error?
        for attempt in 0..<2 {
            var req = URLRequest(url: url)
            req.httpMethod = method
            req.setValue("Bearer \(bearer)", forHTTPHeaderField: "Authorization")
            req.setValue(referer, forHTTPHeaderField: "HTTP-Referer")
            req.setValue(appTitle, forHTTPHeaderField: "X-Title")
            if let body {
                req.setValue("application/json", forHTTPHeaderField: "Content-Type")
                req.httpBody = body
            }

            let (data, resp) = try await session.data(for: req)
            guard let http = resp as? HTTPURLResponse else {
                throw TryOnError("OpenRouter returned non-HTTP response.")
            }

            if (200..<300).contains(http.statusCode) {
                return (data, http)
            }

            let bodyText = String(data: data, encoding: .utf8) ?? ""
            let isQuotaOrCredits = http.statusCode == 402
                || (http.statusCode == 429 && bodyText.localizedCaseInsensitiveContains("credit"))
                || (http.statusCode == 429 && bodyText.localizedCaseInsensitiveContains("quota"))

            let retryable = (http.statusCode == 429 && !isQuotaOrCredits) || (500..<600).contains(http.statusCode)
            lastError = Self.mapHTTPError(statusCode: http.statusCode, data: data)
            if retryable && attempt == 0 {
                try await Task.sleep(nanoseconds: 2_000_000_000)
                continue
            }
            throw lastError!
        }
        throw lastError ?? TryOnError("OpenRouter request failed.")
    }

    private static func mapHTTPError(statusCode: Int, data: Data) -> TryOnError {
        if let parsed = try? JSONDecoder().decode(ErrorEnvelope.self, from: data) {
            return TryOnError("OpenRouter HTTP \(statusCode): \(parsed.error.message)")
        }
        let raw = String(data: data, encoding: .utf8) ?? "Unknown error"
        return TryOnError("OpenRouter HTTP \(statusCode): \(raw)")
    }

    private static func decodeBase64Image(_ raw: String) throws -> Data {
        let b64: String
        if let commaIdx = raw.firstIndex(of: ","), raw[..<commaIdx].contains("base64") {
            b64 = String(raw[raw.index(after: commaIdx)...])
        } else {
            b64 = raw
        }
        guard let decoded = Data(base64Encoded: b64, options: .ignoreUnknownCharacters) else {
            throw TryOnError("Failed to base64-decode generated image from OpenRouter.")
        }
        return decoded
    }

    // MARK: - Wire DTOs

    private struct Envelope<T: Decodable>: Decodable {
        let data: T
    }

    private struct ErrorEnvelope: Decodable {
        let error: APIError
        struct APIError: Decodable {
            let message: String
        }
    }

    private struct ImagesResponse: Decodable {
        let id: String?
        let data: [ImageItem]
        let usage: WireUsage?

        struct ImageItem: Decodable {
            let b64JSON: String?
            let url: String?
            let mediaType: String?

            enum CodingKeys: String, CodingKey {
                case b64JSON = "b64_json"
                case url
                case mediaType = "media_type"
            }
        }

        struct WireUsage: Decodable {
            let promptTokens: Int?
            let completionTokens: Int?
            let totalTokens: Int?
            let cost: Double?
            let costDetails: CostDetails?

            enum CodingKeys: String, CodingKey {
                case promptTokens = "prompt_tokens"
                case completionTokens = "completion_tokens"
                case totalTokens = "total_tokens"
                case cost
                case costDetails = "cost_details"
            }

            struct CostDetails: Decodable {
                let upstreamInferenceCost: Double?
                let upstreamInferencePromptCost: Double?
                let upstreamInferenceCompletionsCost: Double?

                enum CodingKeys: String, CodingKey {
                    case upstreamInferenceCost = "upstream_inference_cost"
                    case upstreamInferencePromptCost = "upstream_inference_prompt_cost"
                    case upstreamInferenceCompletionsCost = "upstream_inference_completions_cost"
                }
            }
        }
    }
}
