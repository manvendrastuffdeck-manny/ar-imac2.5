import Foundation

// ar-imac2.5: Meta Muse Image 2 on the Meta Model API (https://api.meta.ai/v1/images/edits), for LK2.0 Try On.
// 2.5.1 (22 Dec 2026): Muse Image 2 only (Muse Image 1 removed), and `exactSize` for the edit route in MuseTryOn.swift.
//
// What is different from MAI on OpenRouter:
//  * Flat $0.01 per returned image. Image tokens are not billed; failed calls are not billed.
//  * Muse Image 2 renders the exact size asked for (any aspect from 1:4 to 4:1, 262,144 to 4,608,000 pixels).
//  * Muse Image 2 refers to inputs as @Image1, @Image2 ... in send order, and EVERY @ImageN mention counts toward its
//    10-image cap (HTTP 400 "prompt gives the planner 11 images" with 4 images and the full Try On prompt). This
//    client therefore tags only the FIRST mention of each "Image N" in the app's prompt and leaves later mentions
//    as plain text, so TryOnPrompt / StyleModels need no change.
//  * No setting controls retouching, skin or edit strength. The only options are model, prompt, images, size, n,
//    output_format, response_format, reasoning_strength (low made results slightly worse), moderation and
//    safety_identifier. Muse Image 2 rejects temperature, stream and response_format "url".

public enum MuseModel: String, CaseIterable, Codable, Sendable {
    case muse2 = "muse-image-2.0"

    public var displayName: String {
        switch self {
        case .muse2: return "Muse Image 2"
        }
    }

    /// dev.meta.ai/docs/pricing-rate-limits (read 18 Dec 2026): $0.01 per returned image.
    public var usdPerImage: Double { 0.01 }

    /// Up to 10 input images per call. The app sends at most 5.
    public var maxInputImages: Int { 10 }
}

public struct MuseClient: Sendable {
    public static let editsURL = URL(string: "https://api.meta.ai/v1/images/edits")!
    private let key: String
    private let session: URLSession

    public init(key: String, timeout: TimeInterval = 300) {
        self.key = key.trimmingCharacters(in: .whitespacesAndNewlines)
        let cfg = URLSessionConfiguration.default
        cfg.timeoutIntervalForRequest = timeout
        cfg.timeoutIntervalForResource = timeout
        self.session = URLSession(configuration: cfg)
    }

    /// Muse Image 2 only: "Image 3" -> "@Image3" at the first mention of each number; later mentions stay plain.
    public static func tagImages(_ prompt: String, model: MuseModel) -> String {
        guard model == .muse2,
              let re = try? NSRegularExpression(pattern: #"\bImage (\d+)"#) else { return prompt }
        let ns = prompt as NSString
        var out = "", last = 0
        var seen = Set<String>()
        for m in re.matches(in: prompt, range: NSRange(location: 0, length: ns.length)) {
            let n = ns.substring(with: m.range(at: 1))
            out += ns.substring(with: NSRange(location: last, length: m.range.location - last))
            if seen.insert(n).inserted {
                out += "@Image\(n)"
            } else {
                out += ns.substring(with: m.range)
            }
            last = m.range.location + m.range.length
        }
        out += ns.substring(from: last)
        return out
    }

    /// "WxH" Muse Image 2 accepts: sides rounded up to a multiple of 16, total pixels kept within 262,144...4,608,000.
    /// PP2 1152 x 2048, PP1 1024 x 1280 and 1024 x 1536 pass unchanged.
    public static func size(width: Int, height: Int) -> String {
        var w = Double(max(width, 16)), h = Double(max(height, 16))
        let px = w * h
        if px > 4_608_000 { let s = (4_608_000 / px).squareRoot(); w *= s; h *= s }
        if px < 262_144 { let s = (262_144 / px).squareRoot(); w *= s; h *= s }
        let r16 = { (v: Double) -> Int in Int((v / 16).rounded(.up)) * 16 }
        var W = r16(w), H = r16(h)
        while W * H > 4_608_000 { if W >= H { W -= 16 } else { H -= 16 } }
        return "\(W)x\(H)"
    }

    /// The size exactly as given when Muse Image 2 accepts it, else the rounded one. The edit route asks for the
    /// base photo's own size, so the picture is not re-composed: a size inside the limits "comes back exactly as
    /// you asked, even when a side isn't a multiple of 16" (dev.meta.ai/docs/muse-image, read 22 Dec 2026).
    public static func exactSize(width: Int, height: Int) -> String {
        let px = width * height
        let ratio = Double(width) / Double(max(height, 1))
        guard width > 0, height > 0, px >= 262_144, px <= 4_608_000, ratio >= 0.25, ratio <= 4 else {
            return size(width: width, height: height)
        }
        return "\(width)x\(height)"
    }

    /// One `POST /v1/images/edits` (JSON body, images as data URLs). Returns the picture, Meta's `x-request-id` and usage.
    /// `images`: base64 strings, data URLs or https URLs, in the same order the prompt numbers them.
    public func edit(
        prompt: String,
        images: [String],
        model: MuseModel = .muse2,
        width: Int,
        height: Int,
        exactSize: Bool = false,
        user: String? = nil,
        pid: String? = nil,
        pose: String? = nil
    ) async throws -> (imageData: Data, requestID: String, usage: TryOnUsage) {
        guard !key.isEmpty else { throw TryOnError("Meta Muse key missing. Add META_MUSE_API_KEY to TryOnSecrets.plist.") }
        guard !images.isEmpty else { throw TryOnError("MuseClient.edit needs at least 1 reference image.") }
        guard images.count <= model.maxInputImages else {
            throw TryOnError("\(model.displayName) takes at most \(model.maxInputImages) images per call (got \(images.count)).")
        }
        let refs: [[String: String]] = images.map { raw in
            let url = raw.hasPrefix("data:") || raw.hasPrefix("https://") || raw.hasPrefix("http://")
                ? raw : "data:image/jpeg;base64,\(raw)"
            return ["image_url": url]
        }
        var body: [String: Any] = [
            "model": model.rawValue,
            "prompt": Self.tagImages(prompt, model: model),
            "images": refs,
            "size": exactSize ? Self.exactSize(width: width, height: height) : Self.size(width: width, height: height),
            "n": 1,
            "output_format": "jpeg",
            "response_format": "b64_json",
        ]
        if let user, !user.isEmpty { body["safety_identifier"] = String(user.prefix(64)) }
        let payload = try JSONSerialization.data(withJSONObject: body)

        var lastError: TryOnError?
        for attempt in 0..<2 {
            var req = URLRequest(url: Self.editsURL)
            req.httpMethod = "POST"
            req.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization")
            req.setValue("application/json", forHTTPHeaderField: "Content-Type")
            req.httpBody = payload
            let (data, resp) = try await session.data(for: req)
            guard let http = resp as? HTTPURLResponse else { throw TryOnError("Meta returned a non-HTTP response.") }
            if (200..<300).contains(http.statusCode) {
                let decoded = try JSONDecoder().decode(ImagesResponse.self, from: data)
                guard let b64 = decoded.data.first?.b64JSON, let png = Data(base64Encoded: b64, options: .ignoreUnknownCharacters) else {
                    throw TryOnError("Meta returned no image.")
                }
                let requestID = http.value(forHTTPHeaderField: "x-request-id") ?? ""
                let usage = TryOnUsage(
                    backend: "meta",
                    model: model.rawValue,
                    generationID: requestID,
                    pid: pid,
                    pose: pose,
                    userTag: user,
                    promptTokens: decoded.usage?.inputTokens,
                    completionTokens: decoded.usage?.outputTokens,
                    totalTokens: decoded.usage?.totalTokens,
                    costUSD: model.usdPerImage
                )
                return (png, requestID, usage)
            }
            lastError = Self.mapError(status: http.statusCode, data: data)
            if attempt == 0 && (http.statusCode == 429 || http.statusCode >= 500) {
                let wait = Double(http.value(forHTTPHeaderField: "retry-after") ?? "") ?? 3
                try await Task.sleep(nanoseconds: UInt64(min(wait, 20) * 1_000_000_000))
                continue
            }
            throw lastError!
        }
        throw lastError ?? TryOnError("Meta request failed.")
    }

    private static func mapError(status: Int, data: Data) -> TryOnError {
        if let env = try? JSONDecoder().decode(ErrorEnvelope.self, from: data) {
            return TryOnError("Meta HTTP \(status) \(env.error.code ?? ""): \(env.error.message ?? "")")
        }
        return TryOnError("Meta HTTP \(status): \(String(data: data, encoding: .utf8) ?? "")")
    }

    private struct ImagesResponse: Decodable {
        struct Item: Decodable { let b64JSON: String?; enum CodingKeys: String, CodingKey { case b64JSON = "b64_json" } }
        struct Usage: Decodable {
            let inputTokens: Int?, outputTokens: Int?, totalTokens: Int?
            enum CodingKeys: String, CodingKey { case inputTokens = "input_tokens", outputTokens = "output_tokens", totalTokens = "total_tokens" }
        }
        let data: [Item]
        let usage: Usage?
    }

    private struct ErrorEnvelope: Decodable {
        struct Body: Decodable { let message: String?; let code: String? }
        let error: Body
    }
}
