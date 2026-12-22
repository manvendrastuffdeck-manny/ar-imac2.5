import Foundation

/// AR-iMac 2.3: image generation and the face read, straight on OpenAI's API. Replaces `FalClient.swift`.
/// One call per picture: OpenAI answers with the finished image, so there is no queue, ticket, polling or download.
/// Images are passed in the same way as before (data URIs, in slot order), so the prompts' "Image 1, Image 2…"
/// numbering is unchanged: OpenAI keeps the order of the `image[]` parts.
struct OpenAIClient {
    let key: String

    private static let session: URLSession = {
        let c = URLSessionConfiguration.ephemeral
        // a high-quality edit takes about 40 to 150 s and sends nothing until the picture is done
        c.timeoutIntervalForRequest = 300
        c.timeoutIntervalForResource = 330
        c.waitsForConnectivity = true
        return URLSession(configuration: c)
    }()

    /// `POST /v1/images/edits`. Returns the PNG and OpenAI's request id (kept in the manifest, as fal's was).
    /// `size` defaults to the Try On slide's size; the Style feed passes its own.
    /// `model` defaults to `TryOnConfig.model`; `TryOnRouter` passes the backend's own model ID (ar-imac2.4).
    func edit(prompt: String, images: [String], size: (width: Int, height: Int)? = nil,
              model: String = TryOnConfig.model) async throws -> (png: Data, requestID: String) {
        guard !key.isEmpty else { throw TryOnError.noKey }
        let w = size?.width ?? TryOnConfig.imageWidth, h = size?.height ?? TryOnConfig.imageHeight
        let boundary = "lk2-\(UUID().uuidString)"
        var body = Data()
        func text(_ s: String) { body.append(Data(s.utf8)) }
        func field(_ name: String, _ value: String) {
            text("--\(boundary)\r\nContent-Disposition: form-data; name=\"\(name)\"\r\n\r\n\(value)\r\n")
        }
        field("model", model)
        field("prompt", prompt)
        field("size", "\(w)x\(h)")
        field("quality", TryOnConfig.quality)
        field("n", "1")
        field("output_format", "png")
        for (i, uri) in images.enumerated() {
            guard let (mime, data) = Self.decode(uri) else { throw TryOnError("An input photo could not be read. Try again.") }
            text("--\(boundary)\r\nContent-Disposition: form-data; name=\"image[]\"; filename=\"image\(i + 1).\(mime == "image/png" ? "png" : "jpg")\"\r\nContent-Type: \(mime)\r\n\r\n")
            body.append(data)
            text("\r\n")
        }
        text("--\(boundary)--\r\n")

        var r = URLRequest(url: URL(string: "https://api.openai.com/v1/images/edits")!)
        r.httpMethod = "POST"
        r.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization")
        r.setValue("multipart/form-data; boundary=\(boundary)", forHTTPHeaderField: "Content-Type")

        // one more try when OpenAI is busy (429 rate limit, 5xx). A timeout is not retried: it may already be billed.
        for attempt in 0..<2 {
            try Task.checkCancellation()
            let (data, resp) = try await Self.session.upload(for: r, from: body)
            let http = resp as? HTTPURLResponse, code = http?.statusCode ?? 0
            if code == 200, let j = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
               let b64 = (j["data"] as? [[String: Any]])?.first?["b64_json"] as? String,
               let png = Data(base64Encoded: b64) {
                return (png, http?.value(forHTTPHeaderField: "x-request-id") ?? "")
            }
            let busy = (code == 429 && Self.code(data) != "insufficient_quota") || code >= 500
            if attempt == 0 && busy {
                let wait = Double(http?.value(forHTTPHeaderField: "retry-after") ?? "") ?? 5
                try await Task.sleep(nanoseconds: UInt64(min(wait, 20) * 1_000_000_000))
                continue
            }
            throw TryOnError(Self.describe(code, data))
        }
        throw TryOnError("The studio could not be reached. Try again.")
    }

    /// Asks a vision model about one image and returns its text answer (`POST /v1/chat/completions`).
    /// Used to read the customer's face attributes from the scan photo: a short, cheap call.
    func vision(prompt: String, system: String, image: String, model: String = TryOnConfig.visionModel) async throws -> String {
        guard !key.isEmpty else { throw TryOnError.noKey }
        var r = URLRequest(url: URL(string: "https://api.openai.com/v1/chat/completions")!)
        r.httpMethod = "POST"
        r.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization")
        r.setValue("application/json", forHTTPHeaderField: "Content-Type")
        let body: [String: Any] = [
            "model": model,
            "temperature": 0,
            "max_completion_tokens": 300,
            "messages": [
                ["role": "system", "content": system],
                ["role": "user", "content": [
                    ["type": "text", "text": prompt],
                    ["type": "image_url", "image_url": ["url": image, "detail": "low"]],
                ]],
            ],
        ]
        r.httpBody = try JSONSerialization.data(withJSONObject: body)
        let (data, resp) = try await Self.session.data(for: r)
        let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
        guard code == 200, let j = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let msg = (j["choices"] as? [[String: Any]])?.first?["message"] as? [String: Any],
              let out = msg["content"] as? String else {
            throw TryOnError(Self.describe(code, data))
        }
        return out
    }

    /// "data:image/jpeg;base64,…" → ("image/jpeg", bytes)
    private static func decode(_ uri: String) -> (String, Data)? {
        guard uri.hasPrefix("data:"), let comma = uri.firstIndex(of: ",") else { return nil }
        let head = uri[uri.index(uri.startIndex, offsetBy: 5)..<comma]
        let mime = head.split(separator: ";").first.map(String.init) ?? "image/jpeg"
        guard let data = Data(base64Encoded: String(uri[uri.index(after: comma)...])) else { return nil }
        return (mime, data)
    }

    private static func error(_ data: Data) -> [String: Any] {
        ((try? JSONSerialization.jsonObject(with: data) as? [String: Any])?["error"] as? [String: Any]) ?? [:]
    }

    private static func code(_ data: Data) -> String { (error(data)["code"] as? String) ?? "" }

    /// OpenAI's error bodies: `{"error": {"message": "...", "type": "...", "code": "..."}}`.
    private static func describe(_ code: Int, _ data: Data) -> String {
        let e = error(data)
        let message = (e["message"] as? String) ?? ""
        let kind = ((e["code"] as? String) ?? "") + " " + ((e["type"] as? String) ?? "")
        let lower = (message + " " + kind).lowercased()
        if code == 401 || code == 403 { return "The OpenAI key was not accepted. Check TryOnSecrets.plist." }
        if lower.contains("insufficient_quota") || lower.contains("billing") { return "The OpenAI account is out of credit." }
        if code == 429 { return "Too many requests at once. Try again in a moment." }
        if lower.contains("moderation") || lower.contains("safety") || lower.contains("content_policy") {
            return "The studio declined this photo. Try a different scan."
        }
        let tail = message.isEmpty ? "" : ": " + String(message.prefix(140))
        return "The studio could not make this photo (\(code))\(tail)"
    }
}
