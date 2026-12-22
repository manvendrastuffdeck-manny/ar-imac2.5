import SwiftUI
import ImageIO

// ar-imac2.5.1 (22 Dec 2026): the library screen. A grid of try-on sheets, newest first; tap one to see it full
// screen, zoom in, save it to Photos, share it with its separate pictures, or delete it.
//
// Show it from a Library button, for example:
//     .sheet(isPresented: $showLibrary) { TryOnLibraryView() }
// Plain system styling on purpose: restyle it with the app's own fonts and colours.

@available(iOS 17.0, macOS 14.0, *)
public struct TryOnLibraryView: View {
    @State private var entries: [TryOnLibraryEntry] = []
    @State private var open: TryOnLibraryEntry?
    @State private var confirmClear = false
    @State private var autoSave = TryOnLibrary.autoSave
    @State private var export: TryOnExport?
    @State private var exporting = false
    @Environment(\.dismiss) private var dismiss

    public init() {}

    public var body: some View {
        NavigationStack {
            ScrollView {
                if entries.isEmpty {
                    Text("No try-ons yet. Every try-on you make is kept here.")
                        .font(.callout).foregroundStyle(.secondary).multilineTextAlignment(.center)
                        .padding(40)
                } else {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 160), spacing: 12)], spacing: 16) {
                        ForEach(entries) { e in
                            Button { open = e } label: { card(e) }
                                .buttonStyle(.plain)
                                .accessibilityLabel("\(e.title), PID \(e.pid), \(e.model), \(e.views.count) of 3 views")
                        }
                    }
                    .padding(16)
                }
            }
            .navigationTitle("Library")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Close") { dismiss() } }
                ToolbarItem(placement: .primaryAction) {
                    NavigationLink { TryOnPIDListView(close: { dismiss() }) } label: { Text("Test PIDs") }
                }
                ToolbarItem(placement: .primaryAction) {
                    Menu {
                        Button(exporting ? "Preparing…" : "Export everything (zip)") {
                            exporting = true
                            Task {
                                let url = await TryOnLibrary.shared.exportZip()
                                exporting = false
                                export = url.map(TryOnExport.init)
                            }
                        }.disabled(entries.isEmpty || exporting)
                        Toggle("Save sheets to Photos", isOn: $autoSave)
                        Button("Delete all", role: .destructive) { confirmClear = true }.disabled(entries.isEmpty)
                    } label: {
                        Image(systemName: "ellipsis.circle").accessibilityLabel("Library options")
                    }
                }
            }
            .confirmationDialog("Delete every try-on in the library?", isPresented: $confirmClear, titleVisibility: .visible) {
                Button("Delete all", role: .destructive) { Task { await TryOnLibrary.shared.deleteAll() } }
            } message: {
                Text("Sheets already saved to Photos stay in Photos.")
            }
            .onChange(of: autoSave) { _, on in UserDefaults.standard.set(on, forKey: TryOnLibrary.autoSaveKey) }
            .task { await reload() }
            .onReceive(NotificationCenter.default.publisher(for: TryOnLibrary.changed)) { _ in Task { await reload() } }
            .sheet(item: $open) { e in TryOnLibrarySheetView(entry: e) }
            .sheet(item: $export) { x in TryOnShareView(url: x.url) }
        }
    }

    private func reload() async { entries = await TryOnLibrary.shared.entries() }

    private func card(_ e: TryOnLibraryEntry) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            TryOnLibraryImage(url: TryOnLibrary.shared.sheetURL(e.id), stamp: e.date, maxPixel: 700)
                .aspectRatio(3216.0 / 4828.0, contentMode: .fit)
                .clipShape(RoundedRectangle(cornerRadius: 10))
                .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(.quaternary, lineWidth: 1))
            Text(e.title).font(.footnote.weight(.semibold)).lineLimit(2)
            Text("PID \(e.pid) · \(e.model)").font(.caption).foregroundStyle(.secondary).lineLimit(1)
            Text("\(e.date.formatted(date: .abbreviated, time: .shortened)) · \(e.views.count) of 3 views")
                .font(.caption).foregroundStyle(.secondary).lineLimit(1)
        }
    }
}

/// One sheet, full screen: pinch or double-tap to zoom, drag to move.
@available(iOS 17.0, macOS 14.0, *)
struct TryOnLibrarySheetView: View {
    let entry: TryOnLibraryEntry
    @State private var scale: CGFloat = 1
    @State private var base: CGFloat = 1
    @State private var offset: CGSize = .zero
    @State private var held: CGSize = .zero
    @State private var note: String?
    @State private var confirmDelete = false
    @State private var export: TryOnExport?
    @Environment(\.dismiss) private var dismiss

    private var url: URL { TryOnLibrary.shared.sheetURL(entry.id) }

    var body: some View {
        NavigationStack {
            GeometryReader { geo in
                TryOnLibraryImage(url: url, stamp: entry.date, maxPixel: 4096)
                    .aspectRatio(contentMode: .fit)
                    .scaleEffect(scale)
                    .offset(offset)
                    .frame(width: geo.size.width, height: geo.size.height)
                    .contentShape(Rectangle())
                    .gesture(
                        MagnifyGesture()
                            .onChanged { v in scale = min(max(base * v.magnification, 1), 8) }
                            .onEnded { _ in
                                base = scale
                                if scale == 1 { offset = .zero; held = .zero }
                            }
                            .simultaneously(with: DragGesture()
                                .onChanged { v in
                                    guard scale > 1 else { return }
                                    offset = CGSize(width: held.width + v.translation.width, height: held.height + v.translation.height)
                                }
                                .onEnded { _ in held = offset })
                    )
                    .onTapGesture(count: 2) {
                        withAnimation(.easeOut(duration: 0.2)) {
                            if scale > 1 { scale = 1; base = 1; offset = .zero; held = .zero } else { scale = 3; base = 3 }
                        }
                    }
                    .accessibilityLabel("Try-on sheet for \(entry.title). Your photos on top, then the product photos, then the try-on pictures.")
                    .accessibilityHint("Pinch or double-tap to zoom")
            }
            .background(Color.white)
            .navigationTitle("PID \(entry.pid)")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Close") { dismiss() } }
                ToolbarItemGroup(placement: .primaryAction) {
                    Button {
                        Task {
                            let ok = await TryOnLibrary.shared.saveToPhotos(entry.id)
                            note = ok ? "Saved to Photos" : "Couldn't save. Allow Photos access for LK 2.0 in Settings."
                        }
                    } label: { Image(systemName: "square.and.arrow.down").accessibilityLabel("Save sheet to Photos") }
                    Menu {
                        ShareLink("Share the sheet", item: url)
                        ShareLink("Share all pictures", items: TryOnLibrary.shared.files(entry.id))
                        Button("Share the full record (zip)") {
                            Task { export = await TryOnLibrary.shared.exportZip(entry.id).map(TryOnExport.init) }
                        }
                    } label: {
                        Image(systemName: "square.and.arrow.up").accessibilityLabel("Share")
                    }
                    Button(role: .destructive) { confirmDelete = true } label: {
                        Image(systemName: "trash").accessibilityLabel("Delete this try-on")
                    }
                }
            }
            .confirmationDialog("Delete this try-on from the library?", isPresented: $confirmDelete, titleVisibility: .visible) {
                Button("Delete", role: .destructive) {
                    Task { await TryOnLibrary.shared.delete(entry.id); dismiss() }
                }
            }
            .sheet(item: $export) { x in TryOnShareView(url: x.url) }
            .alert(note ?? "", isPresented: Binding(get: { note != nil }, set: { if !$0 { note = nil } })) {
                Button("OK", role: .cancel) {}
            }
        }
    }
}

/// A zip made for sharing.
struct TryOnExport: Identifiable {
    let url: URL
    var id: String { url.path }
}

/// The system share sheet for one file (AirDrop, Files, Mail…).
@available(iOS 17.0, macOS 14.0, *)
struct TryOnShareView: View {
    let url: URL
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            VStack(spacing: 16) {
                Image(systemName: "doc.zipper").font(.system(size: 44)).foregroundStyle(.secondary)
                Text(url.lastPathComponent).font(.footnote).multilineTextAlignment(.center)
                Text("Has the photos, the product photos, every try-on picture, the prompts, checks, timings and the scan's measurements.")
                    .font(.caption).foregroundStyle(.secondary).multilineTextAlignment(.center)
                ShareLink(item: url) { Label("Share", systemImage: "square.and.arrow.up").frame(maxWidth: .infinity) }
                    .buttonStyle(.borderedProminent)
            }
            .padding(24)
            .navigationTitle("Full record")
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Close") { dismiss() } } }
        }
        .presentationDetents([.medium])
    }
}

/// Our test frames, and a box to open any other PID. Opening goes through the app's own product link
/// (`lk2://product/<pid>`), which reads the product live from the catalogue.
@available(iOS 17.0, macOS 14.0, *)
struct TryOnPIDListView: View {
    struct Item: Decodable, Identifiable {
        let pid, brand, type, colour, shape, rim: String
        var id: String { pid }
    }

    let close: () -> Void
    @State private var items: [Item] = []
    @State private var query = ""
    @Environment(\.openURL) private var openURL

    private var typed: String? {
        let q = query.trimmingCharacters(in: .whitespaces)
        return (4...10).contains(q.count) && q.allSatisfy({ $0.isASCII && $0.isNumber }) ? q : nil
    }
    private var shown: [Item] {
        let q = query.trimmingCharacters(in: .whitespaces).lowercased()
        guard !q.isEmpty else { return items }
        return items.filter { "\($0.pid) \($0.brand) \($0.colour) \($0.shape) \($0.rim) \($0.type)".lowercased().contains(q) }
    }

    var body: some View {
        List {
            if let pid = typed, !items.contains(where: { $0.pid == pid }) {
                Button("Open PID \(pid)") { go(pid) }
            }
            ForEach(["eyeglasses", "sunglasses"], id: \.self) { type in
                let rows = shown.filter { $0.type == type }
                if !rows.isEmpty {
                    Section("\(type.capitalized) · \(rows.count)") {
                        ForEach(rows) { i in
                            Button { go(i.pid) } label: {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text("\(i.brand) · \(i.pid)").font(.body.weight(.medium)).foregroundStyle(.primary)
                                    Text([i.colour, i.shape, i.rim].filter { !$0.isEmpty }.joined(separator: " · "))
                                        .font(.caption).foregroundStyle(.secondary)
                                }
                            }
                        }
                    }
                }
            }
        }
        .searchable(text: $query, prompt: "PID, brand, colour or shape")
        .navigationTitle("Test PIDs")
        .task {
            guard items.isEmpty, let url = Bundle.main.url(forResource: "tryon_pids", withExtension: "json"),
                  let d = try? Data(contentsOf: url) else { return }
            items = (try? JSONDecoder().decode([Item].self, from: d)) ?? []
        }
    }

    private func go(_ pid: String) {
        guard let url = URL(string: "lk2://product/\(pid)") else { return }
        close()
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { openURL(url) }
    }
}

/// A picture file decoded off the main thread at no more than `maxPixel` on its long side.
/// `stamp` changes when the file is drawn again, so the picture reloads.
@available(iOS 17.0, macOS 14.0, *)
struct TryOnLibraryImage: View {
    let url: URL
    let stamp: Date
    let maxPixel: Int
    @State private var image: CGImage?

    var body: some View {
        ZStack {
            Color(white: 0.95)
            if let image {
                Image(decorative: image, scale: 1).resizable().interpolation(.high)
            }
        }
        .task(id: "\(url.path)|\(stamp.timeIntervalSince1970)") {
            let (u, m) = (url, maxPixel)
            image = await Task.detached(priority: .userInitiated) { () -> CGImage? in
                guard let src = CGImageSourceCreateWithURL(u as CFURL, nil) else { return nil }
                let opts: [CFString: Any] = [
                    kCGImageSourceCreateThumbnailFromImageAlways: true,
                    kCGImageSourceCreateThumbnailWithTransform: true,
                    kCGImageSourceThumbnailMaxPixelSize: m,
                ]
                return CGImageSourceCreateThumbnailAtIndex(src, 0, opts as CFDictionary)
            }.value
        }
    }
}
