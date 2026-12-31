import Foundation
import CoreGraphics
import ImageIO
import Vision
import simd

// Try On with Meta Muse Image 2 (AR-iMac 2.5.11, 31 Dec 2026).
//
// The edit route of AR-iMac 2.5.1 (the natural results of 22 and 23 Dec), with its two edits in the other order, so the pose
// is set before the eyewear goes on:
//
//   studio   once per face scan and view: this view's scan photo -> the same photo on a white studio backdrop, in a dark
//            grey top, in the locked pose. 2.5.1's studio step, plus the top and one pose sentence.
//   eyewear  once per product and view: that picture + catalogue photos -> the same picture wearing the product.
//            2.5.1's eyewear step; a side view sends the end of the arm behind the ear (2.5.10).
//
// What 2.5.5 to 2.5.8 added to the prompts is gone again: lens and grain wording, long pose and skin lists, a framing rule,
// new light, a black top. With all of that the model redrew the face and the pictures looked made up. Keep these prompts
// short. The top is dark grey on purpose: with a black top the face does not come out natural.
// Pictures go from call to call as JPEG, as in 2.5.1. The skin colour is held on the phone, with no extra call.
// 2.5.11: `finish` softens the grain on the skin and adds a little warmth and blush (the Ideogram look), on the phone, never on
// the eyewear, eyes or brows. `Finish.on = false` turns it off.
//
// Cost: $0.03 per scan, then $0.01 a view. Each call takes about 10 s; the three studio pictures start right after the scan.
//
// Needs MuseClient.swift, and `TryOnError` / `TryOnUsage` from the app (TryOnTypes.swift, OpenRouterClient.swift).

public enum MuseTryOn {

    /// What the prompt says about the product, plus its catalogue photos. All words come from the catalogue data
    /// (`TryOnProductInfo`): nothing is written per product.
    public struct Product: Sendable {
        /// `info.eyewear`, for example "Grey full rim rectangle eyeglasses".
        public var eyewear: String
        /// `info.lens`, for example "clear lenses" or "brown tinted lenses".
        public var lens: String
        /// `info.temple`, for example "Black Stainless Steel temple arms".
        public var temple: String
        public var templeMM: String
        public var frameWidthMM: String
        public var sunglasses: Bool
        /// Sunglasses only: copy the lenses from the catalogue photos and do not name their colour. Leave it false:
        /// false is the wording every tested result used. True is untested (for a wrong catalogue lens-colour word).
        public var lensFromPhoto: Bool
        /// Catalogue photos as data URLs or https URLs. Front and temple are required.
        public var frontImage: String
        public var threeQuarterImage: String?
        public var templeImage: String

        public init(eyewear: String, lens: String, temple: String, templeMM: String = "", frameWidthMM: String = "",
                    sunglasses: Bool = false, lensFromPhoto: Bool = false,
                    frontImage: String, threeQuarterImage: String? = nil, templeImage: String) {
            self.eyewear = eyewear; self.lens = lens; self.temple = temple; self.templeMM = templeMM
            self.frameWidthMM = frameWidthMM; self.sunglasses = sunglasses; self.lensFromPhoto = lensFromPhoto
            self.frontImage = frontImage; self.threeQuarterImage = threeQuarterImage; self.templeImage = templeImage
        }
    }

    public struct Picture: Sendable {
        public let imageData: Data
        /// Meta's request id.
        public let requestID: String
        public let usage: TryOnUsage
        public let prompt: String
    }

    /// The size of every picture on this route.
    public static let width = 1024, height = 1536

    // MARK: 1 · the studio picture

    /// What the customer wears in the finished picture. One rule in the prompt: the app does not know or store anyone's
    /// gender, so the model picks from the photo. Dark grey, never black: with a black top the face does not come out natural.
    public static let outfit = "a plain dark grey top: for a woman a fitted short-sleeve top with a wide square neckline, for a man a "
        + "round-neck T-shirt"

    /// The pose lock: front straight, sides at about 20 degrees, head upright. `yaw`: how far the head is turned in the scan
    /// photo, degrees, when face tracking measured it. Saying what is off in the photo is what moves the head; a pose
    /// description alone left it where it was (29 Dec tests). `turn`: the photo is a front photo and this is a side view.
    static func posePrompt(isFront: Bool, lookingLeft: Bool, yaw: Double? = nil, turn: Bool = false) -> String {
        if isFront {
            return "a straight front portrait: the face points directly at the camera, the head upright, the chin level, the shoulders "
                + "square, the eyes on the lens."
                + (abs(yaw ?? 0) > 8 ? " In this photo the head is turned to one side: turn the face straight to the camera." : "")
        }
        let s = lookingLeft ? "left" : "right", turned = abs(yaw ?? 20)
        let fix: String
        if turn {
            fix = " In this photo the head faces the camera: turn the head and shoulders to the \(s)."
        } else {
            fix = " In this photo the head leans to one side: set it upright, with the chin level."
                + (turned > 25.5 ? " It is also turned too far: turn the face back towards the camera until the far cheek is clearly in view."
                    : turned < 14 ? " It is also barely turned: turn it further to the \(s)." : "")
        }
        return "a three-quarter portrait: head and shoulders turned about 20 degrees so the nose points to the \(s) of the picture, both "
            + "eyes fully visible, the eyes on the lens." + fix
    }

    /// The studio step of AR-iMac 2.5.1 with the top and the pose added. The only image is this view's scan photo.
    public static func studioPrompt(isFront: Bool, lookingLeft: Bool, yaw: Double? = nil, turn: Bool = false) -> String {
        [
            "Task: edit this photo. This is a photo edit, not a new image.",
            "Change only three things. The background: a seamless pure white studio backdrop. The top: \(outfit). The pose, the same for "
                + "every customer whatever the photo shows: \(posePrompt(isFront: isFront, lookingLeft: lookingLeft, yaw: yaw, turn: turn))",
            "Keep unchanged: the person exactly as photographed: the face and every facial feature, skin tone and skin texture, expression, "
                + "hair and its outline, any facial hair, ears, neck and jewellery; the framing; the light and shading on the face. Do not "
                + "retouch, smooth, slim or restyle the person. Do not change anything else.",
        ].joined(separator: "\n\n")
    }

    /// Makes one studio picture. `photo` is this view's tall scan photo (the front one when `turn`), `skin` the front scan
    /// photo whose skin colour all three views take.
    public static func makeStudio(client: MuseClient, photo: Data, skin: Data, isFront: Bool, lookingLeft: Bool, yaw: Double? = nil,
                                  turn: Bool = false, user: String? = nil, pose: String? = nil) async throws -> Picture {
        let prompt = studioPrompt(isFront: isFront, lookingLeft: lookingLeft, yaw: yaw, turn: turn)
        let out = try await client.edit(prompt: prompt, images: [dataURL(photo)], width: width, height: height, exactSize: true,
                                        user: user, pose: pose)
        return Picture(imageData: matchSkin(picture: out.imageData, photo: skin), requestID: out.requestID, usage: out.usage, prompt: prompt)
    }

    // MARK: 2 · the eyewear

    /// The eyewear step of AR-iMac 2.5.1 (the front view word for word). Image 1 is the studio picture; the catalogue photos follow in the
    /// order front, three-quarter, temple. `nearTemple` is `TryOnPose.nearTemple`.
    public static func eyewearPrompt(product p: Product, isFront: Bool, nearTemple: String) -> String {
        let f = 2
        let q: Int? = p.threeQuarterImage == nil ? nil : 3
        let t = q == nil ? 3 : 4
        let donors = ([f, q].compactMap { $0 }.map { "Image \($0)" }.joined(separator: ", ")) + " and Image \(t)"
        let views = q == nil ? "front and temple side" : "front, three-quarter and temple side"
        let temple = p.temple + (p.templeMM.isEmpty ? "" : ", about \(p.templeMM) mm long")
        let width = p.frameWidthMM.isEmpty ? "" : " The frame is about \(p.frameWidthMM) mm wide; keep that real size on the face."
        let lens: String
        if p.sunglasses && p.lensFromPhoto {
            lens = ", and the same lens tint, gradient and darkness as shown there."
        } else {
            lens = ", with \(p.lens)."
        }
        let tint = p.sunglasses && !p.lensFromPhoto ? " Keep the lens tint as dark as in the catalogue photos." : ""
        // 22 Dec: a side view came back with a plain sleeve where the catalogue arm carries the brand print.
        // 29 Dec (2.5.10): the arm's end was drawn across the outside of the ear in about 1 of 6 side views, because the
        // wording asked for the arm "to the tip". A side view no longer names the tip, and says the end is behind the ear.
        let near = isFront ? "" :
            " The arm facing the camera shows its outer side: copy it from the arm nearest the camera in Image \(t), "
            + "part by part from the hinge to the ear, with each sleeve, section, print or lettering it carries at the "
            + "same place along the arm and readable. Do not draw a plain arm and do not move any part. The arm stops being "
            + "visible where it reaches the top of the ear: the rest of it is behind the ear, out of sight. Draw nothing of the "
            + "eyewear on the ear."
        return [
            "Task: edit Image 1. This is a photo edit, not a new image.",
            "Inputs: Image 1 is the customer's own photo. It is the base: keep it. \(donors) are catalogue photos of one "
            + "eyewear product (\(views)): \(p.eyewear). Use them only as the reference for the eyewear; take nothing "
            + "else from them.",
            "Change only this: put this eyewear on the customer in Image 1, seated on the nose and ears at the head "
            + "angle the photo already has, with the small shadows a real frame would cast in this light. If the customer "
            + "already wears glasses or sunglasses in Image 1, replace them with this product.",
            "Eyewear: the same frame shape, proportions, colour and finish, rim thickness and bridge as Image \(f)\(lens)"
            + "\(width)\(tint) Temple arms as in Image \(t): \(temple), with the same thickness, \(isFront ? "hinge, tip" : "hinge") and "
            + "every logo or print in the same place. In this shot \(nearTemple).\(near)",
            "Keep unchanged from Image 1: the face and every facial feature, skin tone and skin texture, expression, "
            + "hair and hairline, any facial hair, the head position and angle, the background, the clothing, the lighting, "
            + "the framing and the camera angle. It is the same photograph of the same person with the eyewear added. Do not "
            + "retouch, smooth, slim or restyle the person. Do not change anything else.",
        ].joined(separator: "\n\n")
    }

    /// Puts the product on a studio picture made by `makeStudio` for the same view.
    public static func make(client: MuseClient, studio: Data, product: Product, isFront: Bool, nearTemple: String,
                            user: String? = nil, pid: String? = nil, pose: String? = nil) async throws -> Picture {
        let images = [dataURL(studio), product.frontImage] + [product.threeQuarterImage].compactMap { $0 } + [product.templeImage]
        let prompt = eyewearPrompt(product: product, isFront: isFront, nearTemple: nearTemple)
        let out = try await client.edit(prompt: prompt, images: images, width: width, height: height, exactSize: true,
                                        user: user, pid: pid, pose: pose)
        let held = holdSkin(picture: out.imageData, studio: studio)
        return Picture(imageData: finish(picture: held, studio: studio), requestID: out.requestID, usage: out.usage, prompt: prompt)
    }

    // MARK: the tall photo

    /// A 2:3 head-and-shoulders crop around the face, `width` pixels wide (1024 x 1536): the photo the studio picture is made
    /// from and the "before" picture of the library sheet. `face` is the face box in the image's pixel space with the origin at the
    /// top left, as `FacePrep.faces` returns it. Where the photo is too short for 2:3 the box gets narrower, never
    /// shorter. Nil when the box would be tiny.
    public static func tallCrop(_ cg: CGImage, face: CGRect, width: Int = 1024, margin: CGFloat = 1.0) -> CGImage? {
        let W = CGFloat(cg.width), H = CGFloat(cg.height)
        let cx = face.midX, cy = face.midY - 0.1 * face.height
        let half = max(face.width, face.height) * (0.5 + margin)
        let top = max(0, cy - half)
        let bh = min(3 * half, H - top, 1.5 * W)
        let bw = bh / 1.5
        guard bw > 64, bh > 96 else { return nil }
        let left = min(max(0, cx - bw / 2), W - bw)
        let box = CGRect(x: left.rounded(.down), y: top.rounded(.down), width: bw.rounded(.down), height: bh.rounded(.down))
        guard let crop = cg.cropping(to: box) else { return nil }
        let outW = width, outH = Int((CGFloat(width) * CGFloat(crop.height) / CGFloat(crop.width)).rounded())
        guard let ctx = CGContext(data: nil, width: outW, height: outH, bitsPerComponent: 8, bytesPerRow: 0,
                                  space: CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB(),
                                  bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return nil }
        ctx.interpolationQuality = .high
        ctx.draw(crop, in: CGRect(x: 0, y: 0, width: outW, height: outH))
        return ctx.makeImage()
    }

    /// Where the head is in a camera frame, from face tracking: its middle as a share of the frame (0...1, y from
    /// the top) and how much of the frame's height to keep (1 = all of it; smaller when the person stood further
    /// away, so the head comes out the same size in every photo).
    public struct HeadAnchor: Sendable {
        public var x: CGFloat, y: CGFloat, zoom: CGFloat
        public init(x: CGFloat, y: CGFloat, zoom: CGFloat) { self.x = x; self.y = y; self.zoom = zoom }
    }

    /// A 2:3 photo cut around a tracked head, the same way for the front and the side photos: the head's middle
    /// sits on the centre line, 40% down from the top, at one size. Returns nil when the anchor is unusable.
    public static func tallCrop(_ cg: CGImage, head: HeadAnchor, width: Int = 1024) -> CGImage? {
        let W = CGFloat(cg.width), H = CGFloat(cg.height)
        guard head.x.isFinite, head.y.isFinite, head.zoom.isFinite, (0...1).contains(head.x), (0...1).contains(head.y) else { return nil }
        let bh = min(H * min(1, max(0.5, head.zoom)), 1.5 * W)
        let bw = bh / 1.5
        guard bw > 64, bh > 96 else { return nil }
        let left = min(max(0, head.x * W - bw / 2), W - bw)
        let top = min(max(0, head.y * H - 0.40 * bh), H - bh)
        let box = CGRect(x: left.rounded(.down), y: top.rounded(.down), width: bw.rounded(.down), height: bh.rounded(.down))
        guard let crop = cg.cropping(to: box) else { return nil }
        let outH = width * 3 / 2
        guard let ctx = CGContext(data: nil, width: width, height: outH, bitsPerComponent: 8, bytesPerRow: 0,
                                  space: CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB(),
                                  bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return nil }
        ctx.interpolationQuality = .high
        ctx.draw(crop, in: CGRect(x: 0, y: 0, width: width, height: outH))
        return ctx.makeImage()
    }

    // MARK: skin colour

    /// Gives a studio portrait the skin colour of the scan photo: one even change for all skin, measured on the two faces (the
    /// poses differ, so not place by place). All three views aim at the front photo, so they match each other. Left on its
    /// own the model makes skin redder. Hair, cloth and backdrop keep their colour. Unchanged when a face is not found.
    public static func matchSkin(picture: Data, photo: Data) -> Data {
        guard let size = pixelSize(of: picture), var px = rgba(picture, size.width, size.height), let ps = pixelSize(of: photo) else { return picture }
        func own(_ data: Data, _ w: Int, _ h: Int) -> SIMD3<Float>? {
            let sw = 256, sh = max(1, 256 * h / w)
            guard let big = rgba(data, w, h), let face = faceBox(big, w, h), let p = rgba(data, sw, sh) else { return nil }
            var v: [SIMD3<Float>] = []
            let x0 = max(0, Int(face.minX * CGFloat(sw))), x1 = min(sw, Int(face.maxX * CGFloat(sw)))
            let y0 = max(0, Int(face.minY * CGFloat(sh))), y1 = min(sh, Int(face.maxY * CGFloat(sh)))
            guard x1 > x0, y1 > y0 else { return nil }
            for y in y0..<y1 { for x in x0..<x1 { let c = lab(p, y * sw + x); if skin(c) { v.append(c) } } }
            return v.count > (x1 - x0) * (y1 - y0) / 12 ? median(v) : nil
        }
        guard let now = own(picture, size.width, size.height), let want = own(photo, ps.width, ps.height) else { return picture }
        // limits: a coloured lamp or a dark room must not dye the portrait
        let light = min(max(want.x - now.x, -6), 6)
        let red = min(max(want.y / now.y, 0.55), 1.5), yellow = min(max(want.z / now.z, 0.55), 1.5)
        let chroma = max(12, (now.y * now.y + now.z * now.z).squareRoot())
        for i in 0..<(size.width * size.height) {
            let v = lab(px, i), k = warmth(v, chroma)
            guard k > 0 else { continue }
            let o = rgb(SIMD3(v.x + light * k, v.y * (1 + (red - 1) * k), v.z * (1 + (yellow - 1) * k)))      // scaled, so shadows do not go grey
            px[i * 4] = o.x; px[i * 4 + 1] = o.y; px[i * 4 + 2] = o.z
        }
        return encode(px, size.width, size.height, png: picture.starts(with: [0x89, 0x50, 0x4E, 0x47])) ?? picture
    }

    /// Puts the portrait's skin colour back after the eyewear edit, which shifts it a little. Same pose, so it is compared
    /// place by place. Only a smooth colour difference is moved, never detail. It is measured on the face alone; black, grey
    /// and white (hair, top, backdrop) and the eyewear keep their colour. Unchanged when no face or no skin is found.
    public static func holdSkin(picture: Data, studio: Data) -> Data {
        guard let size = pixelSize(of: picture), var px = rgba(picture, size.width, size.height) else { return picture }
        let w = size.width, h = size.height, step = 4, sw = w / step, sh = h / step, n = sw * sh
        guard sw > 32, sh > 32, let p2 = rgba(picture, sw, sh), let p1 = rgba(studio, sw, sh),
              let face = faceBox(px, w, h) else { return picture }
        let l2 = (0..<n).map { lab(p2, $0) }, l1 = (0..<n).map { lab(p1, $0) }

        // the skin of the face, seen in both pictures
        let fx0 = max(0, Int(face.minX * CGFloat(sw))), fx1 = min(sw, Int(face.maxX * CGFloat(sw)))
        let fy0 = max(0, Int((face.minY - 0.15 * face.height) * CGFloat(sh))), fy1 = min(sh, Int(face.maxY * CGFloat(sh)))
        guard fx1 > fx0, fy1 > fy0 else { return picture }
        var at: [Int] = []
        for y in fy0..<fy1 { for x in fx0..<fx1 where skin(l2[y * sw + x]) && skin(l1[y * sw + x]) { at.append(y * sw + x) } }
        guard at.count > (fx1 - fx0) * (fy1 - fy0) / 12 else { return picture }
        let usual = median(at.map { l1[$0] - l2[$0] }), now = median(at.map { l2[$0] })
        // a tinted lens inside the face box changes in another way than the skin does
        at = at.filter { let e = l1[$0] - l2[$0] - usual; return abs(e.x) < 14 && abs(e.y) < 8 && abs(e.z) < 10 }

        var d = [[Float]](repeating: [Float](repeating: 0, count: n), count: 3), m = [Float](repeating: 0, count: n)
        for i in at {
            let e = simd_clamp(l1[i] - l2[i], SIMD3(repeating: -20), SIMD3(repeating: 20))
            m[i] = 1
            for c in 0..<3 { d[c][i] = e[c] }
        }
        let r = max(2, sw / 32), mb = blur(m, sw, sh, r)
        for c in 0..<3 {
            let b = blur(d[c], sw, sh, r)
            for i in 0..<n { d[c][i] = (b[i] + 0.05 * usual[c]) / (mb[i] + 0.05) }      // away from the face: the usual change
        }

        // the eyewear: what the edit added and does not look like this person's skin
        var keep = [Float](repeating: 1, count: n)
        for y in fy0..<fy1 { for x in max(0, fx0 - sw / 16)..<min(sw, fx1 + sw / 16) {
            let i = y * sw + x
            if simd_length(l2[i] + usual - l1[i]) > 12, simd_length(l2[i] - now) > 14 { keep[i] = 0 }
        } }
        // only areas, such as a tinted lens: a thin line is mostly the frame's shadow on the skin
        keep = near(near(keep, sw, sh, max), sw, sh, min)
        keep = blur(keep, sw, sh, 1)
        let chroma = max(12, (now.y * now.y + now.z * now.z).squareRoot())

        px.withUnsafeMutableBufferPointer { p in
            for y in 0..<h {
                let fy = min(max((Float(y) + 0.5) / Float(step) - 0.5, 0), Float(sh - 1)), y0 = Int(fy), y1 = min(y0 + 1, sh - 1), ty = fy - Float(y0)
                for x in 0..<w {
                    let i = (y * w + x) * 4
                    let v = lab(p[i], p[i + 1], p[i + 2]), k = warmth(v, chroma)
                    guard k > 0 else { continue }
                    let fx = min(max((Float(x) + 0.5) / Float(step) - 0.5, 0), Float(sw - 1)), x0 = Int(fx), x1 = min(x0 + 1, sw - 1), tx = fx - Float(x0)
                    func mix(_ a: [Float]) -> Float {
                        (a[y0 * sw + x0] * (1 - tx) + a[y0 * sw + x1] * tx) * (1 - ty) + (a[y1 * sw + x0] * (1 - tx) + a[y1 * sw + x1] * tx) * ty
                    }
                    let o = rgb(v + SIMD3(mix(d[0]), mix(d[1]), mix(d[2])) * k * mix(keep))
                    p[i] = o.x; p[i + 1] = o.y; p[i + 2] = o.z
                }
            }
        }
        return encode(px, w, h, png: picture.starts(with: [0x89, 0x50, 0x4E, 0x47])) ?? picture
    }

    // MARK: finish (2.5.11)

    /// The finish's strength. Measured on 18 phone views (31 Dec 2026): Muse skin had about 25% more fine grain than the
    /// Ideogram endpoint's, 3.5 less red (a*) and 2 to 4 darker (L*). These numbers bring it most of the way there.
    public enum Finish {
        /// Share of the finest grain (detail under a 3 x box blur of radius 1) and of the next band (radius 1 -> 2) taken off the skin.
        public static var fine: Float = 0.8, mid: Float = 0.5
        /// Skin colour: L* + light (less on light skin, none from L* 68 up), a* x red, b* x yellow, plus blush a* on the cheeks.
        public static var light: Float = 4, red: Float = 1.25, yellow: Float = 1.06, blush: Float = 1
        public static var on = true
    }

    /// Softens the grain on the skin and gives it a little warmth and blush, like the Ideogram look. Only the face (forehead
    /// included) and the neck under it are touched, and only skin there: never the eyewear (everything the eyewear edit changed
    /// against `studio`, with a margin around frame lines), the eyes, the brows, hair, beard, the top or the backdrop.
    /// Unchanged when no face is found. Prototype and numbers: open-source-testing/comfyui/muse-finish/.
    public static func finish(picture: Data, studio: Data) -> Data {
        guard Finish.on, let size = pixelSize(of: picture), var px = rgba(picture, size.width, size.height),
              let cg = image(px, size.width, size.height), let parts = faceParts(cg, size.width, size.height) else { return picture }
        let w = size.width, h = size.height, n = w * h
        var lab0 = [SIMD3<Float>](repeating: .zero, count: n)
        for i in 0..<n { lab0[i] = lab(px, i) }

        // this face's skin colour
        let fw = parts.faceWidth, chin = parts.jaw.map(\.y).max() ?? 0
        let x0 = w / 4, x1 = 3 * w / 4, y0 = max(0, Int(parts.browY - 0.2 * fw)), y1 = min(h, Int(parts.browY + 0.7 * fw))
        guard y1 > y0 else { return picture }
        var sample: [SIMD3<Float>] = []
        for y in Swift.stride(from: y0, to: y1, by: 2) { for x in Swift.stride(from: x0, to: x1, by: 2) where skin(lab0[y * w + x]) { sample.append(lab0[y * w + x]) } }
        guard sample.count > 125 else { return picture }
        let now = median(sample), chroma = max(12, (now.y * now.y + now.z * now.z).squareRoot())

        // the eyewear, on a 4 x smaller grid: what the edit changed that is not this skin, grown about 16 px
        let step = 4, sw = w / step, sh = h / step
        guard sw > 32, sh > 32, let p2 = rgba(picture, sw, sh), let p1 = rgba(studio, sw, sh) else { return picture }
        let l2 = (0..<(sw * sh)).map { lab(p2, $0) }, l1 = (0..<(sw * sh)).map { lab(p1, $0) }
        let both = (0..<(sw * sh)).filter { skin(l1[$0]) && skin(l2[$0]) }
        guard both.count > 50 else { return picture }
        let usual = median(both.map { l1[$0] - l2[$0] })
        var wear = (0..<(sw * sh)).map { i -> Float in simd_length(l2[i] + usual - l1[i]) > 10 && simd_length(l2[i] - now) > 12 ? 1 : 0 }
        wear = blur(near(near(wear, sw, sh, max), sw, sh, max), sw, sh, 1)

        // eyes and brows keep their detail; the face and the neck are the only places touched
        let feat = blur(mask(w, h) { ctx in
            ctx.setLineWidth(14); ctx.setLineJoin(.round)
            for p in parts.eyesAndBrows where p.count > 2 { ctx.addLines(between: p); ctx.closePath(); ctx.drawPath(using: .fillStroke) }
        }, w, h, 4)
        let xl = parts.jaw.map(\.x).min() ?? 0, xr = parts.jaw.map(\.x).max() ?? 0, lift = chin - parts.browY
        let place = blur(mask(w, h) { ctx in
            var outline = parts.jaw.first!.x < parts.jaw.last!.x ? parts.jaw : parts.jaw.reversed()
            for k in (0...14).reversed() {      // an arch over the brows, right to left
                let x = xl + (xr - xl) * CGFloat(k) / 14, t = (x - (xl + xr) / 2) / max((xr - xl) / 2, 1)
                outline.append(CGPoint(x: x, y: parts.browY - 0.45 * lift * max(0, 1 - t * t).squareRoot()))
            }
            ctx.addLines(between: outline); ctx.closePath(); ctx.fillPath()
            ctx.fill(CGRect(x: xl - 0.25 * fw, y: chin - 0.15 * fw, width: xr - xl + 0.5 * fw, height: CGFloat(h)))
        }, w, h, max(3, Int(0.05 * fw)))
        var blushAt = [Float](repeating: 0, count: n)
        let r2 = Float(2 * pow(0.16 * fw, 2))
        for c in parts.cheeks {
            for y in max(0, Int(c.y - 0.5 * fw))..<min(h, Int(c.y + 0.5 * fw)) { for x in max(0, Int(c.x - 0.5 * fw))..<min(w, Int(c.x + 0.5 * fw)) {
                let d = Float((CGFloat(x) - c.x) * (CGFloat(x) - c.x) + (CGFloat(y) - c.y) * (CGFloat(y) - c.y))
                blushAt[y * w + x] = max(blushAt[y * w + x], expf(-d / r2))
            } }
        }

        // how much each pixel takes: skin, outside the eyewear, inside the face and neck, and not much darker than this skin
        var ms = [Float](repeating: 0, count: n), mc = [Float](repeating: 0, count: n)
        for y in 0..<h {
            let fy = min(max((Float(y) + 0.5) / Float(step) - 0.5, 0), Float(sh - 1)), gy0 = Int(fy), gy1 = min(gy0 + 1, sh - 1), ty = fy - Float(gy0)
            for x in 0..<w {
                let i = y * w + x, v = lab0[i]
                let k = warmth(v, chroma)
                guard k > 0, place[i] > 0 else { continue }
                let fx = min(max((Float(x) + 0.5) / Float(step) - 0.5, 0), Float(sw - 1)), gx0 = Int(fx), gx1 = min(gx0 + 1, sw - 1), tx = fx - Float(gx0)
                let e = (wear[gy0 * sw + gx0] * (1 - tx) + wear[gy0 * sw + gx1] * tx) * (1 - ty) + (wear[gy1 * sw + gx0] * (1 - tx) + wear[gy1 * sw + gx1] * tx) * ty
                let t = min(max((v.x - (now.x - 26)) / 12, 0), 1)
                let c = k * max(0, 1 - e) * place[i] * t * t * (3 - 2 * t)
                mc[i] = c; ms[i] = c * (1 - min(feat[i], 1))
            }
        }

        // 1 grain: take part of the two finest bands off
        for ch in 0..<3 {
            let f = (0..<n).map { Float(px[$0 * 4 + ch]) }
            let g1 = blur(f, w, h, 1), g2 = blur(f, w, h, 2)
            for i in 0..<n where ms[i] > 0 {
                let o = f[i] - ms[i] * (Finish.fine * (f[i] - g1[i]) + Finish.mid * (g1[i] - g2[i]))
                px[i * 4 + ch] = UInt8(min(max(o.rounded(), 0), 255))
            }
        }
        // 2 colour: a little light, warmth and blush
        let up = Finish.light * min(max((68 - now.x) / 14, 0), 1)
        for i in 0..<n where mc[i] > 0 {
            let v = lab(px, i), c = mc[i]
            let o = rgb(SIMD3(v.x + up * c, v.y * (1 + (Finish.red - 1) * c) + Finish.blush * blushAt[i] * c, v.z * (1 + (Finish.yellow - 1) * c)))
            px[i * 4] = o.x; px[i * 4 + 1] = o.y; px[i * 4 + 2] = o.z
        }
        return encode(px, w, h, png: picture.starts(with: [0x89, 0x50, 0x4E, 0x47])) ?? picture
    }

    /// Face parts in pixels, y from the top: eye and brow outlines, the jaw line (ear to ear through the chin), the brow
    /// height, two cheek points and the face width.
    private struct FaceParts { var eyesAndBrows: [[CGPoint]]; var jaw: [CGPoint]; var browY: CGFloat; var cheeks: [CGPoint]; var faceWidth: CGFloat }
    private static func faceParts(_ cg: CGImage, _ w: Int, _ h: Int) -> FaceParts? {
        let ask = VNDetectFaceLandmarksRequest()
        try? VNImageRequestHandler(cgImage: cg).perform([ask])
        guard let f = ask.results?.max(by: { $0.boundingBox.width < $1.boundingBox.width }), let lm = f.landmarks,
              let jaw0 = lm.faceContour, let le = lm.leftEye, let re = lm.rightEye, let lb = lm.leftEyebrow, let rb = lm.rightEyebrow,
              let lips = lm.outerLips else { return nil }
        let size = CGSize(width: w, height: h)
        func pts(_ r: VNFaceLandmarkRegion2D) -> [CGPoint] { r.pointsInImage(imageSize: size).map { CGPoint(x: $0.x, y: CGFloat(h) - $0.y) } }
        let jaw = pts(jaw0), eyes = [pts(le), pts(re)], brows = [pts(lb), pts(rb)], mouth = pts(lips)
        guard jaw.count > 4, let ml = mouth.min(by: { $0.x < $1.x }), let mr = mouth.max(by: { $0.x < $1.x }) else { return nil }
        let fw = (jaw.map(\.x).max() ?? 0) - (jaw.map(\.x).min() ?? 0)
        func mid(_ p: [CGPoint]) -> CGPoint { CGPoint(x: p.map(\.x).reduce(0, +) / CGFloat(p.count), y: p.map(\.y).reduce(0, +) / CGFloat(p.count)) }
        let el = mid(eyes[0]), er = mid(eyes[1])
        let (eyeL, eyeR) = el.x < er.x ? (el, er) : (er, el)
        let cheeks = [CGPoint(x: (eyeL.x + ml.x) / 2 - 0.06 * fw, y: (eyeL.y + ml.y) / 2), CGPoint(x: (eyeR.x + mr.x) / 2 + 0.06 * fw, y: (eyeR.y + mr.y) / 2)]
        let browY = brows.flatMap { $0 }.map(\.y).reduce(0, +) / CGFloat(brows.flatMap { $0 }.count)
        guard fw > 40 else { return nil }
        return FaceParts(eyesAndBrows: eyes + brows, jaw: jaw, browY: browY, cheeks: cheeks, faceWidth: fw)
    }

    /// A 0...1 mask drawn with Core Graphics, in pixels with y from the top.
    private static func mask(_ w: Int, _ h: Int, _ draw: (CGContext) -> Void) -> [Float] {
        var g = [UInt8](repeating: 0, count: w * h)
        g.withUnsafeMutableBytes { buf in
            guard let ctx = CGContext(data: buf.baseAddress, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w,
                                      space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue) else { return }
            ctx.translateBy(x: 0, y: CGFloat(h)); ctx.scaleBy(x: 1, y: -1)
            ctx.setFillColor(gray: 1, alpha: 1); ctx.setStrokeColor(gray: 1, alpha: 1)
            draw(ctx)
        }
        return g.map { Float($0) / 255 }
    }

    /// The largest face as a share of the picture, y from the top.
    private static func faceBox(_ px: [UInt8], _ w: Int, _ h: Int) -> CGRect? {
        guard let cg = image(px, w, h) else { return nil }
        let ask = VNDetectFaceRectanglesRequest()
        try? VNImageRequestHandler(cgImage: cg).perform([ask])
        guard let b = ask.results?.max(by: { $0.boundingBox.width < $1.boundingBox.width })?.boundingBox else { return nil }
        return CGRect(x: b.minX, y: 1 - b.maxY, width: b.width, height: b.height)
    }

    private static func median(_ v: [SIMD3<Float>]) -> SIMD3<Float> {
        guard !v.isEmpty else { return .zero }
        return SIMD3(v.map(\.x).sorted()[v.count / 2], v.map(\.y).sorted()[v.count / 2], v.map(\.z).sorted()[v.count / 2])
    }

    /// Clearly skin: used to measure.
    private static func skin(_ v: SIMD3<Float>) -> Bool {
        v.x > 18 && v.x < 92 && v.y > 4 && v.z > 4 && v.y * v.y + v.z * v.z > 90 && v.z < 4 * v.y && v.y < 2.5 * v.z
    }
    /// How much of the change a pixel takes, 0...1: all of it on skin, none on neutral hair, cloth and backdrop, and none on
    /// colours far stronger than this face's skin (`chroma`), such as an orange lens.
    private static func warmth(_ v: SIMD3<Float>, _ chroma: Float) -> Float {
        guard v.y > 0, v.z > 0 else { return 0 }
        let c = (v.y * v.y + v.z * v.z).squareRoot(), t = min(max((c - 3) / 8, 0), 1)
        return t * t * (3 - 2 * t) * min(max((2.3 * chroma - c) / (0.6 * chroma), 0), 1)
    }

    private static let linear: [Float] = (0...255).map { let v = Float($0) / 255; return v <= 0.04045 ? v / 12.92 : powf((v + 0.055) / 1.055, 2.4) }
    private static let gamma: [UInt8] = (0...4095).map {
        let v = Float($0) / 4095; return UInt8(((v <= 0.0031308 ? v * 12.92 : 1.055 * powf(v, 1 / 2.4) - 0.055) * 255).rounded())
    }
    private static func lab(_ p: [UInt8], _ i: Int) -> SIMD3<Float> { lab(p[i * 4], p[i * 4 + 1], p[i * 4 + 2]) }
    private static func lab(_ r: UInt8, _ g: UInt8, _ b: UInt8) -> SIMD3<Float> {
        let r = linear[Int(r)], g = linear[Int(g)], b = linear[Int(b)]
        func f(_ t: Float) -> Float { t > 0.008856 ? cbrtf(t) : 7.787 * t + 16 / 116 }
        let x = f((0.4124564 * r + 0.3575761 * g + 0.1804375 * b) / 0.95047)
        let y = f(0.2126729 * r + 0.7151522 * g + 0.0721750 * b)
        let z = f((0.0193339 * r + 0.1191920 * g + 0.9503041 * b) / 1.08883)
        return SIMD3(116 * y - 16, 500 * (x - y), 200 * (y - z))
    }
    private static func rgb(_ v: SIMD3<Float>) -> SIMD3<UInt8> {
        func g(_ t: Float) -> Float { t > 0.206893 ? t * t * t : (t - 16 / 116) / 7.787 }
        let fy = (v.x + 16) / 116
        let x = g(fy + v.y / 500) * 0.95047, y = g(fy), z = g(fy - v.z / 200) * 1.08883
        func e(_ t: Float) -> UInt8 { gamma[Int(min(max(t, 0), 1) * 4095 + 0.5)] }
        return SIMD3(e(3.2404542 * x - 1.5371385 * y - 0.4985314 * z), e(-0.9692660 * x + 1.8760108 * y + 0.0415560 * z),
                     e(0.0556434 * x - 0.2040259 * y + 1.0572252 * z))
    }

    /// The largest (or smallest) value in each 5 x 5 square.
    private static func near(_ v: [Float], _ w: Int, _ h: Int, _ pick: (Float, Float) -> Float) -> [Float] {
        var a = v, b = v
        for y in 0..<h { for x in 2..<(w - 2) { let i = y * w + x; b[i] = pick(pick(pick(v[i - 2], v[i - 1]), pick(v[i + 1], v[i + 2])), v[i]) } }
        for y in 2..<(h - 2) { for x in 0..<w { let i = y * w + x; a[i] = pick(pick(pick(b[i - 2 * w], b[i - w]), pick(b[i + w], b[i + 2 * w])), b[i]) } }
        return a
    }

    /// Three box blurs, close to a Gaussian.
    private static func blur(_ v: [Float], _ w: Int, _ h: Int, _ r: Int) -> [Float] {
        var a = v, b = v
        for _ in 0..<3 {
            for (len, lines, along, across) in [(w, h, 1, w), (h, w, w, 1)] {
                for line in 0..<lines {
                    let s = line * across
                    var acc: Float = 0
                    for i in -r...r { acc += a[s + min(max(i, 0), len - 1) * along] }
                    for i in 0..<len {
                        b[s + i * along] = acc / Float(2 * r + 1)
                        acc += a[s + min(i + r + 1, len - 1) * along] - a[s + max(i - r, 0) * along]
                    }
                }
                swap(&a, &b)
            }
        }
        return a
    }

    private static func rgba(_ data: Data, _ w: Int, _ h: Int) -> [UInt8]? {
        // the thumbnail call turns a photo upright when it was stored on its side
        guard let src = CGImageSourceCreateWithData(data as CFData, nil),
              let cg = CGImageSourceCreateThumbnailAtIndex(src, 0, [kCGImageSourceCreateThumbnailFromImageAlways: true,
                  kCGImageSourceCreateThumbnailWithTransform: true, kCGImageSourceThumbnailMaxPixelSize: 4096] as CFDictionary) else { return nil }
        var px = [UInt8](repeating: 255, count: w * h * 4)
        let ok = px.withUnsafeMutableBytes { buf -> Bool in
            guard let ctx = CGContext(data: buf.baseAddress, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                                      space: CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB(),
                                      bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return false }
            ctx.interpolationQuality = .high
            ctx.draw(cg, in: CGRect(x: 0, y: 0, width: w, height: h))
            return true
        }
        return ok ? px : nil
    }
    private static func image(_ px: [UInt8], _ w: Int, _ h: Int) -> CGImage? {
        guard let provider = CGDataProvider(data: Data(px) as CFData) else { return nil }
        return CGImage(width: w, height: h, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: w * 4,
                       space: CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB(),
                       bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.noneSkipLast.rawValue), provider: provider,
                       decode: nil, shouldInterpolate: false, intent: .defaultIntent)
    }
    private static func encode(_ px: [UInt8], _ w: Int, _ h: Int, png: Bool) -> Data? {
        let out = NSMutableData()
        guard let cg = image(px, w, h),
              let dst = CGImageDestinationCreateWithData(out, (png ? "public.png" : "public.jpeg") as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(dst, cg, [kCGImageDestinationLossyCompressionQuality: 0.97] as CFDictionary)
        return CGImageDestinationFinalize(dst) ? out as Data : nil
    }

    /// Pixel size of encoded image data, read from its header.
    public static func pixelSize(of data: Data) -> (width: Int, height: Int)? {
        guard let src = CGImageSourceCreateWithData(data as CFData, nil),
              let props = CGImageSourceCopyPropertiesAtIndex(src, 0, nil) as? [CFString: Any],
              let w = props[kCGImagePropertyPixelWidth] as? Int, let h = props[kCGImagePropertyPixelHeight] as? Int,
              w > 0, h > 0 else { return nil }
        // a photo stored turned on its side (EXIF 5 to 8) is shown with width and height swapped
        if let o = props[kCGImagePropertyOrientation] as? Int, o >= 5 { return (h, w) }
        return (w, h)
    }

    static func dataURL(_ data: Data) -> String {
        let png = data.starts(with: [0x89, 0x50, 0x4E, 0x47])
        return "data:image/\(png ? "png" : "jpeg");base64," + data.base64EncodedString()
    }
}
