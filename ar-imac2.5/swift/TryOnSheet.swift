import Foundation
import CoreGraphics
import CoreText
import ImageIO

// ar-imac2.5.1 (22 Dec 2026): one picture that shows a whole try-on, for checking results after a test.
//
//   header   product name, PID, model, date
//   row 1    the photos the customer took (front, left, right)
//   row 2    the catalogue photos of the product that were sent with them (left out when none are given)
//   row 3    the try-on pictures made from them, in the same order as row 1
//
// Every photo is drawn at full size (1024 px wide cells, never cropped), so the sheet can be zoomed to check the
// skin and the temple print. The finished sheet is about 3216 x 4828 px with the product row (3216 x 3668 without), 2 to 4 MB as JPEG.
// Core Graphics only: no UIKit, so it runs off the main thread.

public enum TryOnSheet {

    public struct Cell: Sendable {
        /// Under the picture, for example "Front" or "Front · 18.4 s".
        public var caption: String
        /// Nil draws an empty box with `placeholder`.
        public var image: URL?
        public var placeholder: String

        public init(caption: String, image: URL?, placeholder: String = "Not made yet") {
            self.caption = caption; self.image = image; self.placeholder = placeholder
        }
    }

    public struct Content: Sendable {
        /// Large line at the top: the product name.
        public var title: String
        /// Small lines under it: PID, model, date.
        public var lines: [String]
        public var topLabel: String
        public var top: [Cell]
        public var bottomLabel: String
        public var bottom: [Cell]
        /// The catalogue photos of the product, drawn between the two rows in square cells. Empty: no such row.
        public var productLabel: String
        public var product: [Cell]

        public init(title: String, lines: [String], topLabel: String = "YOUR PHOTOS", top: [Cell],
                    bottomLabel: String = "TRY-ON", bottom: [Cell],
                    productLabel: String = "PRODUCT", product: [Cell] = []) {
            self.title = title; self.lines = lines; self.topLabel = topLabel; self.top = top
            self.bottomLabel = bottomLabel; self.bottom = bottom
            self.productLabel = productLabel; self.product = product
        }
    }

    /// Draws the sheet and returns it as JPEG data. Nil only when the bitmap cannot be made (out of memory).
    public static func render(_ c: Content, cellWidth: Int = 1024, cellHeight: Int = 1536, quality: Double = 0.92) -> Data? {
        let columns = max(c.top.count, c.bottom.count, c.product.count, 1)
        let margin = 48, gap = 24, labelH = 72, captionH = 64
        let headerH = 96 + 52 * max(c.lines.count, 1) + 28
        // product photos are square, so their row is only as tall as it is wide
        var rows: [(label: String, cells: [Cell], cellH: Int)] = [(c.topLabel, c.top, cellHeight)]
        if !c.product.isEmpty { rows.append((c.productLabel, c.product, cellWidth)) }
        rows.append((c.bottomLabel, c.bottom, cellHeight))
        let width = margin * 2 + columns * cellWidth + (columns - 1) * gap
        let height = margin + headerH + rows.reduce(0) { $0 + labelH + $1.cellH + captionH } + margin

        guard let ctx = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                  space: CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB(),
                                  bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return nil }
        ctx.interpolationQuality = .high
        ctx.setFillColor(gray: 1, alpha: 1)
        ctx.fill(CGRect(x: 0, y: 0, width: width, height: height))

        // Core Graphics counts y from the bottom; `top` below is the distance from the top edge.
        func rect(x: Int, top: Int, w: Int, h: Int) -> CGRect {
            CGRect(x: x, y: height - top - h, width: w, height: h)
        }
        let ink = CGColor(gray: 0.07, alpha: 1), soft = CGColor(gray: 0.42, alpha: 1)

        var y = margin
        text(c.title, in: rect(x: margin, top: y, w: width - margin * 2, h: 96), size: 64, bold: true, color: ink, ctx: ctx)
        y += 96
        for line in c.lines {
            text(line, in: rect(x: margin, top: y, w: width - margin * 2, h: 52), size: 36, bold: false, color: soft, ctx: ctx)
            y += 52
        }
        y = margin + headerH

        for (label, cells, cellHeight) in rows {
            text(label, in: rect(x: margin, top: y, w: width - margin * 2, h: labelH), size: 34, bold: true, color: ink, ctx: ctx)
            for i in 0..<columns {
                let x = margin + i * (cellWidth + gap)
                let box = rect(x: x, top: y + labelH, w: cellWidth, h: cellHeight)
                let cell = i < cells.count ? cells[i] : nil
                if let url = cell?.image, let img = load(url) {
                    ctx.draw(img, in: fit(CGSize(width: img.width, height: img.height), into: box))
                } else {
                    ctx.setFillColor(gray: 0.95, alpha: 1)
                    ctx.fill(box)
                    text(cell?.placeholder ?? "", in: box.insetBy(dx: 40, dy: CGFloat(cellHeight) / 2 - 30), size: 36, bold: false,
                         color: soft, ctx: ctx, centred: true)
                }
                text(cell?.caption ?? "", in: rect(x: x, top: y + labelH + cellHeight, w: cellWidth, h: captionH), size: 34,
                     bold: false, color: ink, ctx: ctx)
            }
            y += labelH + cellHeight + captionH
        }

        guard let image = ctx.makeImage() else { return nil }
        let out = NSMutableData()
        guard let dest = CGImageDestinationCreateWithData(out, "public.jpeg" as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(dest, image, [kCGImageDestinationLossyCompressionQuality: quality] as CFDictionary)
        return CGImageDestinationFinalize(dest) ? out as Data : nil
    }

    // MARK: drawing

    /// The picture, turned upright if its file says so.
    static func load(_ url: URL) -> CGImage? {
        guard let src = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
        let opts: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: 4096,
        ]
        return CGImageSourceCreateThumbnailAtIndex(src, 0, opts as CFDictionary)
    }

    /// The largest box of the picture's shape inside `box`, centred: nothing is cropped.
    static func fit(_ size: CGSize, into box: CGRect) -> CGRect {
        guard size.width > 0, size.height > 0 else { return box }
        let s = min(box.width / size.width, box.height / size.height)
        let w = size.width * s, h = size.height * s
        return CGRect(x: box.midX - w / 2, y: box.midY - h / 2, width: w, height: h)
    }

    /// One line of text, vertically centred in `box`, cut with "…" when it is too long.
    static func text(_ string: String, in box: CGRect, size: CGFloat, bold: Bool, color: CGColor, ctx: CGContext,
                     centred: Bool = false) {
        guard !string.isEmpty else { return }
        let font = CTFontCreateUIFontForLanguage(bold ? .emphasizedSystem : .system, size, nil)
            ?? CTFontCreateWithName("Helvetica" as CFString, size, nil)
        let attrs: [CFString: Any] = [kCTFontAttributeName: font, kCTForegroundColorAttributeName: color]
        guard let attributed = CFAttributedStringCreate(nil, string as CFString, attrs as CFDictionary) else { return }
        var line = CTLineCreateWithAttributedString(attributed)
        if CTLineGetTypographicBounds(line, nil, nil, nil) > Double(box.width),
           let dots = CFAttributedStringCreate(nil, "…" as CFString, attrs as CFDictionary),
           let cut = CTLineCreateTruncatedLine(line, Double(box.width), .end, CTLineCreateWithAttributedString(dots)) {
            line = cut
        }
        var ascent: CGFloat = 0, descent: CGFloat = 0
        let w = CGFloat(CTLineGetTypographicBounds(line, &ascent, &descent, nil))
        let x = centred ? box.midX - w / 2 : box.minX
        ctx.textPosition = CGPoint(x: x, y: box.midY - (ascent - descent) / 2)
        CTLineDraw(line, ctx)
    }
}
