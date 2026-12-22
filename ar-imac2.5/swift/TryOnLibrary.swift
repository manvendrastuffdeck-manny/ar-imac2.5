import Foundation
import Photos

// ar-imac2.5.1 (22 Dec 2026): the try-on library. Every finished try-on is kept on the phone as one sheet
// (TryOnSheet: the customer's photos on top, the try-on pictures below) together with the separate pictures, and the
// sheet is also saved to the phone's Photos.
//
// Why: until now nothing a tester made could be looked at again or sent on, so results could not be compared.
//
// Where: Application Support/TryOn/library/<entry>/ (kept out of device backups: it holds face photos). It is a
// folder of its own, so a new face scan, which clears the scan and the picture cache, does not clear the library.
// The library is cleared only from its own screen. Internal test builds only: decide before a public release
// whether customers should have it.
//
// One entry per scan, product and model. Its sheet is drawn again each time another view of that try-on finishes.

public struct TryOnLibraryEntry: Codable, Identifiable, Equatable, Sendable {
    /// Folder name: scan, product and model, made safe for a file name.
    public var id: String
    public var pid: String
    public var title: String
    public var model: String
    public var scanID: String
    public var date: Date
    /// Views that have a try-on picture, in the order front, left, right.
    public var views: [String]
    /// Seconds each view took.
    public var seconds: [String: Double]
    /// How many views the sheet showed when it was last saved to Photos (0 = never).
    public var photosViews: Int
}

public actor TryOnLibrary {
    public static let shared = TryOnLibrary()
    /// Posted on the main thread after the library changes, so a screen showing it can reload.
    public static let changed = Notification.Name("TryOnLibraryChanged")
    /// UserDefaults key. Unset or true: sheets are saved to Photos automatically.
    public static let autoSaveKey = "tryOnLibraryAutoSave"
    public static let viewOrder = ["front", "left", "right"]

    public let root: URL

    public init(root: URL? = nil) {
        if let root {
            self.root = root
        } else {
            let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
                ?? FileManager.default.temporaryDirectory
            self.root = base.appendingPathComponent("TryOn", isDirectory: true).appendingPathComponent("library", isDirectory: true)
        }
    }

    private static let encoder: JSONEncoder = {
        let e = JSONEncoder()
        e.dateEncodingStrategy = .iso8601
        e.outputFormatting = [.prettyPrinted, .sortedKeys]
        return e
    }()
    private static let decoder: JSONDecoder = {
        let d = JSONDecoder()
        d.dateDecodingStrategy = .iso8601
        return d
    }()

    public static var autoSave: Bool {
        UserDefaults.standard.object(forKey: autoSaveKey) == nil || UserDefaults.standard.bool(forKey: autoSaveKey)
    }

    // MARK: files

    public nonisolated func folder(_ id: String) -> URL { root.appendingPathComponent(id, isDirectory: true) }
    public nonisolated func sheetURL(_ id: String) -> URL { folder(id).appendingPathComponent("sheet.jpg") }
    /// The sheet and the separate pictures of one entry, for sharing.
    public nonisolated func files(_ id: String) -> [URL] {
        let all = (try? FileManager.default.contentsOfDirectory(at: folder(id), includingPropertiesForKeys: nil)) ?? []
        return all.filter { $0.pathExtension != "json" }.sorted { $0.lastPathComponent < $1.lastPathComponent }
    }

    static func safe(_ s: String) -> String {
        String(s.map { $0.isLetter || $0.isNumber || $0 == "-" || $0 == "." ? $0 : "_" })
    }

    // MARK: record

    /// Call when a try-on view has been written to disk. Copies the pictures, draws the sheet again and, when
    /// `saveToPhotos` is true and the sheet shows more views than the one already in Photos, saves it there.
    ///
    /// - `inputs`: the customer's photos by view ("front", "left", "right").
    /// - `outputs`: the try-on pictures by view. Only finished views.
    /// - `extras`: any other files of this try-on to keep beside the pictures, by the name to keep them under
    ///   (the run's manifest with its prompts and checks, the scan's measurements, the in-between pictures).
    /// - `products`: the catalogue photos of the product that were sent, by "front", "three_quarter", "temple".
    /// - `saveToPhotos`: pass false while another view of this try-on is still being made, so Photos gets one
    ///   sheet with every view and not one sheet per view.
    @discardableResult
    public func record(
        pid: String,
        title: String,
        model: String,
        scanID: String,
        inputs: [String: URL],
        outputs: [String: URL],
        products: [String: URL] = [:],
        extras: [String: URL] = [:],
        seconds: [String: Double] = [:],
        saveToPhotos: Bool = true
    ) async -> TryOnLibraryEntry? {
        let fm = FileManager.default
        let id = Self.safe("\(scanID)_\(pid)_\(model)")
        let dir = folder(id)
        do {
            try fm.createDirectory(at: dir, withIntermediateDirectories: true)
            var values = URLResourceValues()
            values.isExcludedFromBackup = true
            var r = root
            try? r.setResourceValues(values)
        } catch { return nil }

        // separate pictures, so each can be opened or sent on its own
        var kept: [String: (input: URL?, output: URL?)] = [:]
        for view in Self.viewOrder {
            var pair: (input: URL?, output: URL?) = (nil, nil)
            if let src = inputs[view] { pair.input = copy(src, to: dir.appendingPathComponent("photo_\(view).\(ext(src))")) }
            if let src = outputs[view] { pair.output = copy(src, to: dir.appendingPathComponent("tryon_\(view).\(ext(src))")) }
            kept[view] = pair
        }
        let views = Self.viewOrder.filter { kept[$0]?.output != nil }
        guard !views.isEmpty else { return nil }
        let productNames = [("front", "Front"), ("three_quarter", "Three-quarter"), ("temple", "Temple side")]
        var productCells: [TryOnSheet.Cell] = []
        for (view, caption) in productNames {
            var file = products[view].flatMap { copy($0, to: dir.appendingPathComponent("product_\(view).\(ext($0))")) }
            if file == nil {   // kept from an earlier view of the same try-on
                file = ["jpg", "jpeg", "png"].map { dir.appendingPathComponent("product_\(view).\($0)") }
                    .first { fm.fileExists(atPath: $0.path) }
            }
            productCells.append(.init(caption: caption, image: file, placeholder: "No \(caption.lowercased()) photo"))
        }
        if !productCells.contains(where: { $0.image != nil }) { productCells = [] }

        for (name, src) in extras { _ = copy(src, to: dir.appendingPathComponent(Self.safe(name))) }
        if let d = try? JSONSerialization.data(withJSONObject: Self.deviceInfo(), options: [.prettyPrinted, .sortedKeys]) {
            try? d.write(to: dir.appendingPathComponent("device.json"), options: .atomic)
        }
        let old = entry(id)
        let seconds = (old?.seconds ?? [:]).merging(seconds) { $1 }
        let date = Date()
        let stamp = DateFormatter()
        stamp.dateFormat = "d MMM yyyy, HH:mm"
        func name(_ v: String) -> String { v.prefix(1).uppercased() + v.dropFirst() }
        let content = TryOnSheet.Content(
            title: title,
            lines: ["PID \(pid)  ·  \(model)", "\(stamp.string(from: date))  ·  scan \(scanID)  ·  \(views.count) of 3 views"],
            top: Self.viewOrder.map { .init(caption: name($0), image: kept[$0]?.input, placeholder: "No \($0) photo") },
            bottom: Self.viewOrder.map { v in
                let s = seconds[v].map { "  ·  \(String(format: "%.1f", $0)) s" } ?? ""
                return .init(caption: name(v) + (kept[v]?.output == nil ? "" : s), image: kept[v]?.output)
            },
            productLabel: "PRODUCT  ·  PID \(pid)", product: productCells)
        guard let sheet = TryOnSheet.render(content) else { return nil }
        do { try sheet.write(to: sheetURL(id), options: .atomic) } catch { return nil }

        var e = TryOnLibraryEntry(id: id, pid: pid, title: title, model: model, scanID: scanID, date: date, views: views,
                                  seconds: seconds, photosViews: old?.photosViews ?? 0)
        if saveToPhotos, Self.autoSave, views.count > e.photosViews, await Self.saveToPhotos(sheetURL(id)) {
            e.photosViews = views.count
        }
        write(e)
        await MainActor.run { NotificationCenter.default.post(name: Self.changed, object: nil) }
        return e
    }

    // MARK: full record (for test rounds)

    /// The app build, the phone and its system, so a shared record says what made it.
    static func deviceInfo() -> [String: String] {
        var sys = utsname()
        uname(&sys)
        let machine = withUnsafeBytes(of: &sys.machine) { String(decoding: $0.prefix { $0 != 0 }, as: UTF8.self) }
        let info = Bundle.main.infoDictionary ?? [:]
        return [
            "app": (info["CFBundleIdentifier"] as? String) ?? "",
            "version": (info["CFBundleShortVersionString"] as? String) ?? "",
            "build": (info["CFBundleVersion"] as? String) ?? "",
            "device": machine,
            "system": ProcessInfo.processInfo.operatingSystemVersionString,
        ]
    }

    /// One line per try-on view that ended, also the ones that failed, in `events.jsonl` beside the entries.
    public func log(_ fields: [String: String]) {
        var f = fields
        f["time"] = ISO8601DateFormatter().string(from: Date())
        guard let d = try? JSONSerialization.data(withJSONObject: f, options: [.sortedKeys]) else { return }
        let file = root.appendingPathComponent("events.jsonl")
        try? FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        if let h = try? FileHandle(forWritingTo: file) {
            defer { try? h.close() }
            _ = try? h.seekToEnd()
            try? h.write(contentsOf: d + Data("\n".utf8))
        } else {
            try? (d + Data("\n".utf8)).write(to: file, options: .atomic)
        }
    }

    /// One zip with everything kept for an entry (pictures, sheet, prompts, checks, timings, scan measurements,
    /// device), or for the whole library with the event log when `id` is nil. Nil when it cannot be made.
    public func exportZip(_ id: String? = nil) -> URL? {
        let src = id.map(folder) ?? root
        guard FileManager.default.fileExists(atPath: src.path) else { return nil }
        let stamp = DateFormatter()
        stamp.dateFormat = "yyyyMMdd-HHmm"
        let name = "LK2-tryon-\(id ?? "library")-\(stamp.string(from: Date())).zip"
        let dst = FileManager.default.temporaryDirectory.appendingPathComponent(name)
        try? FileManager.default.removeItem(at: dst)
        var made = false
        var err: NSError?
        // reading a folder "for uploading" hands back a zip of it
        NSFileCoordinator().coordinate(readingItemAt: src, options: [.forUploading], error: &err) { zip in
            made = (try? FileManager.default.copyItem(at: zip, to: dst)) != nil
        }
        return made ? dst : nil
    }

    private func ext(_ url: URL) -> String { url.pathExtension.isEmpty ? "jpg" : url.pathExtension.lowercased() }

    private func copy(_ src: URL, to dst: URL) -> URL? {
        let fm = FileManager.default
        guard fm.fileExists(atPath: src.path) else { return fm.fileExists(atPath: dst.path) ? dst : nil }
        try? fm.removeItem(at: dst)
        do { try fm.copyItem(at: src, to: dst); return dst } catch { return nil }
    }

    private func write(_ e: TryOnLibraryEntry) {
        if let d = try? Self.encoder.encode(e) { try? d.write(to: folder(e.id).appendingPathComponent("entry.json"), options: .atomic) }
    }

    // MARK: read

    public func entry(_ id: String) -> TryOnLibraryEntry? {
        guard let d = try? Data(contentsOf: folder(id).appendingPathComponent("entry.json")) else { return nil }
        return try? Self.decoder.decode(TryOnLibraryEntry.self, from: d)
    }

    /// Newest first.
    public func entries() -> [TryOnLibraryEntry] {
        let dirs = (try? FileManager.default.contentsOfDirectory(at: root, includingPropertiesForKeys: nil)) ?? []
        return dirs.compactMap { entry($0.lastPathComponent) }.sorted { $0.date > $1.date }
    }

    // MARK: change

    public func delete(_ id: String) async {
        try? FileManager.default.removeItem(at: folder(id))
        await MainActor.run { NotificationCenter.default.post(name: Self.changed, object: nil) }
    }

    public func deleteAll() async {
        try? FileManager.default.removeItem(at: root)
        await MainActor.run { NotificationCenter.default.post(name: Self.changed, object: nil) }
    }

    /// Saves one entry's sheet to Photos now (the button in the library). Returns false when the user refused access.
    public func saveToPhotos(_ id: String) async -> Bool {
        guard await Self.saveToPhotos(sheetURL(id)) else { return false }
        if var e = entry(id) { e.photosViews = e.views.count; write(e) }
        return true
    }

    /// Adds a picture file to the phone's Photos. Needs `NSPhotoLibraryAddUsageDescription` in Info.plist (LK2 has it).
    /// Asks for add-only access the first time.
    public static func saveToPhotos(_ file: URL) async -> Bool {
        guard FileManager.default.fileExists(atPath: file.path) else { return false }
        let status = await PHPhotoLibrary.requestAuthorization(for: .addOnly)
        guard status == .authorized || status == .limited else { return false }
        do {
            try await PHPhotoLibrary.shared().performChanges {
                PHAssetCreationRequest.forAsset().addResource(with: .photo, fileURL: file, options: nil)
            }
            return true
        } catch {
            return false
        }
    }
}
