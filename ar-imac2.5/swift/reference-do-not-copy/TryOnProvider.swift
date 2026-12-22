import Foundation

// Unified backend selector & per-generation JSONL ledger for LK2.0 AR Try-On (ar-imac2.5).
// Lets Prakhar switch between OpenAI GPT Image 2.5/2.6, OpenRouter MAI-Image 2.7 / 2.7 Flash and
// (new in 2.5) Meta Muse Image 2 with zero changes to TryOnStore / StyleStore call sites.

public enum TryOnImageBackend: Equatable, Hashable, Sendable {
    case openAI(model: String)
    case openRouterMAI(model: MAIModel)
    case meta(model: MuseModel)

    /// OpenAI model IDs as ar-imac2.3 section 5.0 read them from `GET /v1/models` (2 Dec 2026).
    public static let gpt25 = TryOnImageBackend.openAI(model: "gpt-image-2.5-sunburst")
    public static let gpt26 = TryOnImageBackend.openAI(model: "gpt-image-2.6-sunburst")
    public static let mai27 = TryOnImageBackend.openRouterMAI(model: .mai27)
    public static let mai27Flash = TryOnImageBackend.openRouterMAI(model: .mai27Flash)
    /// ar-imac2.5: Meta Muse Image 2 ($0.01 a picture, 8-18 s). For testing; see README "Choose the model".
    public static let muse2 = TryOnImageBackend.meta(model: .muse2)

    public var id: String {
        switch self {
        case .openAI(let model): return "openai:\(model)"
        case .openRouterMAI(let model): return "openrouter:\(model.rawValue)"
        case .meta(let model): return "meta:\(model.rawValue)"
        }
    }

    /// Put this in `TryOnConfig.cacheVersion`: without it a MAI picture and a GPT picture share one cache folder,
    /// and switching the backend serves the other model's cached photo.
    public var cacheTag: String { id }

    public var displayName: String {
        switch self {
        case .openAI(let model): return "OpenAI (\(model))"
        case .openRouterMAI(let model): return "OpenRouter (\(model.displayName))"
        case .meta(let model): return "Meta (\(model.displayName))"
        }
    }
}

public struct TryOnGenerationResult: Sendable {
    public let imageData: Data
    public let requestID: String
    public let usage: TryOnUsage

    public init(imageData: Data, requestID: String, usage: TryOnUsage) {
        self.imageData = imageData
        self.requestID = requestID
        self.usage = usage
    }
}

/// Thread-safe JSONL audit logger writing per-generation `TryOnUsage` records into Application Support.
/// Ready to forward to LK telemetry or reconcile against OpenRouter `/api/v1/generation?id=...`.
public actor TryOnUsageLog {
    private let fileURL: URL
    private let encoder = JSONEncoder()

    public init(fileURL: URL? = nil) {
        if let fileURL {
            self.fileURL = fileURL
        } else {
            let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
                ?? FileManager.default.temporaryDirectory
            self.fileURL = appSupport
                .appendingPathComponent("LK2TryOn", isDirectory: true)
                .appendingPathComponent("tryon-usage.jsonl")
        }
        self.encoder.outputFormatting = [.sortedKeys]
    }

    public func record(_ usage: TryOnUsage) {
        do {
            let dir = fileURL.deletingLastPathComponent()
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            var line = try encoder.encode(usage)
            line.append(0x0A) // newline

            if FileManager.default.fileExists(atPath: fileURL.path) {
                let handle = try FileHandle(forWritingTo: fileURL)
                try handle.seekToEnd()
                try handle.write(contentsOf: line)
                try handle.close()
            } else {
                try line.write(to: fileURL, options: .atomic)
            }
        } catch {
            // Telemetry logging should never block rendering, but stay visible in debug console.
            print("[TryOnUsageLog] Failed writing usage record: \(error.localizedDescription)")
        }
    }

    public func logPath() -> String {
        fileURL.path
    }
}

public struct TryOnRouter: Sendable {
    public let backend: TryOnImageBackend
    private let openAIClient: OpenAIClient?
    private let openRouterClient: OpenRouterClient?
    private let museClient: MuseClient?
    public let usageLog: TryOnUsageLog?

    public init(
        backend: TryOnImageBackend,
        openAIKey: String = "",
        openRouterKey: String = "",
        museKey: String = "",
        usageLog: TryOnUsageLog? = TryOnUsageLog()
    ) {
        self.backend = backend
        let oaTrimmed = openAIKey.trimmingCharacters(in: .whitespacesAndNewlines)
        let orTrimmed = openRouterKey.trimmingCharacters(in: .whitespacesAndNewlines)
        self.openAIClient = oaTrimmed.isEmpty ? nil : OpenAIClient(key: oaTrimmed)
        self.openRouterClient = orTrimmed.isEmpty ? nil : OpenRouterClient(key: orTrimmed)
        let muTrimmed = museKey.trimmingCharacters(in: .whitespacesAndNewlines)
        self.museClient = muTrimmed.isEmpty ? nil : MuseClient(key: muTrimmed)
        self.usageLog = usageLog
    }

    public func edit(
        prompt: String,
        images: [String],
        size: (width: Int, height: Int)? = nil,
        aspectRatio: String? = nil,
        user: String? = nil,
        pid: String? = nil,
        pose: String? = nil
    ) async throws -> TryOnGenerationResult {
        switch backend {
        case .openAI(let model):
            guard let client = openAIClient else {
                throw TryOnError.noKey
            }
            let (png, requestID) = try await client.edit(prompt: prompt, images: images, size: size, model: model)
            let usage = TryOnUsage(
                backend: "openai",
                model: model,
                generationID: requestID,
                pid: pid,
                pose: pose,
                userTag: user
            )
            await usageLog?.record(usage)
            return TryOnGenerationResult(imageData: png, requestID: requestID, usage: usage)

        case .openRouterMAI(let maiModel):
            guard let client = openRouterClient else {
                throw TryOnError("OpenRouter API key missing. Add OPENROUTER_API_KEY in TryOnSecrets.plist or env.")
            }
            // No silent trimming: the temple view is the last image, so dropping the tail would drop the temple lock.
            // The app sends at most 5 (side view: pose, front, product front, three-quarter, temple); the client throws above 5.
            // Aspect: from the slide size. MAI frames a tight close-up; asked for 2:3 and shown on the 9:16 PP2 slide
            // (which fills and crops the sides), the face covered ~86% of the visible width and the ears were cut off.
            let w = size?.width ?? TryOnConfig.imageWidth, h = size?.height ?? TryOnConfig.imageHeight
            let (imageData, generationID, varUsage) = try await client.edit(
                prompt: prompt,
                images: images,
                model: maiModel,
                aspectRatio: aspectRatio ?? MAIAspect.closest(width: w, height: h),
                user: user,
                pid: pid,
                pose: pose
            )
            await usageLog?.record(varUsage)
            return TryOnGenerationResult(imageData: imageData, requestID: generationID, usage: varUsage)

        case .meta(let museModel):
            guard let client = museClient else {
                throw TryOnError("Meta Muse key missing. Add META_MUSE_API_KEY in TryOnSecrets.plist.")
            }
            // Muse Image 2 renders exactly the slide size (PP2 1152 x 2048), so no aspect mapping is needed.
            // The client tags the prompt's "Image N" for Muse (first mention only, see MuseClient.tagImages).
            let w = size?.width ?? TryOnConfig.imageWidth, h = size?.height ?? TryOnConfig.imageHeight
            let (imageData, requestID, usage) = try await client.edit(
                prompt: prompt, images: images, model: museModel, width: w, height: h, user: user, pid: pid, pose: pose)
            await usageLog?.record(usage)
            return TryOnGenerationResult(imageData: imageData, requestID: requestID, usage: usage)
        }
    }

    /// The face read (Style's `FaceAttributes`). Uses OpenAI when an OpenAI key is set, else OpenRouter's
    /// `openai/gpt-4.1-mini`, so a build with only `OPENROUTER_API_KEY` still reads the face.
    public func vision(prompt: String, system: String, image: String) async throws -> String {
        if let openAIClient { return try await openAIClient.vision(prompt: prompt, system: system, image: image) }
        if let openRouterClient { return try await openRouterClient.vision(prompt: prompt, system: system, image: image) }
        throw TryOnError.noKey
    }
}
