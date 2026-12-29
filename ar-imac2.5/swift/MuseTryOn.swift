import Foundation
import CoreGraphics
import ImageIO

// ar-imac2.5.1 (22 Dec 2026): Try On with Meta Muse Image 2 as a two-step EDIT of the customer's own photo.
//
// Why: the earlier prompt asked Muse to "create a studio portrait" from loose references, and the face came back
// retouched. Meta's Muse team advised: say "edit, not generate", keep the face photo as the preserved base, use the
// product shots only as the reference for the eyewear, and do not let the model re-compose all inputs.
//
// The route (same wording as the AR-iMac Studio, `prompt_muse_edit` + `MUSE_STUDIO_STEP` in pipeline/tryon.py):
//   step 1  base photo + catalogue photos -> the same photo with the eyewear added, at the base photo's own size
//   step 2  the step-1 picture             -> white studio backdrop + black top, camera noise removed
// 2.5.5 (29 Dec 2026): pose lock (20-degree sides, head level), visible clear lenses, no low-light grain, and the temple
// photo again in step 2 so the logo is not redrawn. No colour grade. Tests: 3 people, 2 PIDs, 12 side pictures.
// One request doing both jobs redrew the front face (tested 22 Dec), so the two steps stay separate.
//
// Checked on 10 products and 2 faces (39 pictures): the face held in every picture; one product defect.
// Cost: 2 calls a view = $0.02, about 19 s.
//
// Needs MuseClient.swift, and `TryOnError` / `TryOnUsage` from the app (TryOnTypes.swift, OpenRouterClient.swift).
// It does not use TryOnPrompt, PromptPack or TryOnRouter, so nothing changes for GPT Image or MAI.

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

    public struct Result: Sendable {
        /// The finished picture (step 2).
        public let imageData: Data
        /// The eyewear-only edit (step 1), kept so a change can be traced to the step that made it.
        public let step1Data: Data
        /// Meta's request ids, step 1 then step 2.
        public let requestIDs: [String]
        public let usages: [TryOnUsage]
        public let prompt: String
        public let width: Int
        public let height: Int
    }

    /// How the head sits in one scan photo, degrees, as measured by face tracking (AR-iMac 2.5.5).
    /// yaw: the turn, + = the person's own left. pitch: + = chin up. roll: sideways lean. Nil = not measured.
    public struct HeadAngles: Sendable {
        public var yaw: Double?, pitch: Double?, roll: Double?
        public init(yaw: Double?, pitch: Double? = nil, roll: Double? = nil) { self.yaw = yaw; self.pitch = pitch; self.roll = roll }
    }

    // MARK: pose lock (AR-iMac 2.5.5)

    /// The side views' fixed pose: a 20-degree turn, head level, eyes on the camera. The scan already takes the photo
    /// there; this wording is only sent when a stored photo is off (an older scan at 30 degrees, a raised chin).
    static func sidePose(lookingLeft: Bool, correction: String) -> String {
        let s = lookingLeft ? "left" : "right", o = lookingLeft ? "right" : "left"
        return "Pose: \(correction)a gentle three-quarter portrait, the standard eyewear catalogue angle, whatever angle the photo has now. The "
            + "head is turned only slightly, about 20 degrees, so the nose points a little to the \(s) of the picture. Both eyes and "
            + "both lenses are fully visible, the cheek on the \(s) side is still clearly seen beyond the nose, and the ear on the \(o) "
            + "side is visible. The head is upright: chin level, not raised or lowered, no sideways lean. The shoulders "
            + "are level and turned the same way. The eyes look straight into the camera lens."
    }

    static let frontPose = "a straight front portrait. The face points directly at the camera, the head is upright with the chin "
        + "level, both ears equally visible, the shoulders level, and the eyes look into the lens."

    /// Says what is wrong with this photo's pose, or nil when it is already inside the lock. Naming the fault moved
    /// the head every time; a degree number alone did not (29 Dec tests).
    static func correction(_ a: HeadAngles?, isFront: Bool, lookingLeft: Bool) -> String? {
        guard let a else { return nil }
        let turn = abs(a.yaw ?? 0), pitch = a.pitch ?? 0, roll = abs(a.roll ?? 0)
        var faults: [String] = []
        if isFront, turn > 8 { faults.append("the head is turned to one side: turn the face to point straight at the camera") }
        if !isFront, turn > 25.5 {
            let s = lookingLeft ? "left" : "right", o = lookingLeft ? "right" : "left"
            faults.append("the head is turned too far to the \(s): rotate the face back towards the camera, to the \(o), until the turn is "
                + "\(turn > 30 ? "about half of" : "a little less than") what it is now and the far eye and far cheek are fully in view")
        }
        if pitch > 10 { faults.append("the chin is raised: lower it until the face is level") }
        if pitch < -10 { faults.append("the chin is dropped: raise it until the face is level") }
        if roll > 7 { faults.append("the head leans sideways: straighten it") }
        return faults.isEmpty ? nil : "In Image 1 " + faults.joined(separator: "; ") + ". Correct this. "
    }

    /// Clear lenses on a white studio looked like empty rims (PID 219830, 28 Dec).
    static let clearLenses = "Lenses: both rims hold real clear lenses, not empty openings. Show the glass: a soft, faint studio-light reflection "
        + "across the upper part of each lens, a thin bright edge where the lens meets the rim, and a very slight cool tone "
        + "against the white background. The eyes stay fully visible through them."

    // MARK: prompts

    /// Step 1. Image 1 is the base photo; the catalogue photos follow in the order front, three-quarter, temple.
    /// `nearTemple` is `TryOnPose.nearTemple`.
    /// `angles` + `lookingLeft` (the left view: the nose points to the picture's left) let a photo that is off be corrected
    /// here, in step 1, while the room is still in the picture: done in step 2 it changed the skin colour.
    public static func editPrompt(product p: Product, isFront: Bool, nearTemple: String,
                                  angles: HeadAngles? = nil, lookingLeft: Bool = false) -> String {
        let fix = correction(angles, isFront: isFront, lookingLeft: lookingLeft)
        let pose = fix.map { isFront ? "Pose: \($0)" + frontPose : sidePose(lookingLeft: lookingLeft, correction: $0) }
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
        // 22 Dec: a side view came back with a plain sleeve where the catalogue arm carries the brand print
        let near = isFront ? "" :
            " The arm facing the camera shows its outer side: copy it from the arm nearest the camera in Image \(t), "
            + "part by part from the hinge to the tip, with each sleeve, section, print or lettering it carries at the "
            + "same place along the arm and readable. Do not draw a plain arm and do not move or drop any part."
        return [
            "Task: edit Image 1. This is a photo edit, not a new image.",
            "Inputs: Image 1 is the customer's own photo. It is the base: keep it. \(donors) are catalogue photos of one "
            + "eyewear product (\(views)): \(p.eyewear). Use them only as the reference for the eyewear; take nothing "
            + "else from them.",
            (pose == nil
                ? "Change only this: put this eyewear on the customer in Image 1, seated on the nose and ears at the head angle the photo already has,"
                : "Change only two things. 1: set the pose described below. 2: put this eyewear on the customer in Image 1, seated on the nose and ears,")
            + " with the small shadows a real frame would cast in this light. If the customer "
            + "already wears glasses or sunglasses in Image 1, replace them with this product.",
            pose,
            "Eyewear: the same frame shape, proportions, colour and finish, rim thickness and bridge as Image \(f)\(lens)"
            + "\(width)\(tint) Temple arms as in Image \(t): \(temple), with the same thickness, hinge, tip and "
            + "every logo or print in the same place. In this shot \(nearTemple).\(near)",
            p.sunglasses ? nil : clearLenses,
            "Keep unchanged from Image 1: the face and every facial feature, skin tone and skin texture, expression, "
            + "hair and hairline, any facial hair,\(pose == nil ? " the head position and angle," : "") the background, the clothing, the lighting, "
            + "the framing\(pose == nil ? " and the camera angle" : ""). It is the same photograph of the same person with the eyewear added. Do not "
            + "retouch, smooth, slim or restyle the person. Do not change anything else.",
        ].compactMap { $0 }.joined(separator: "\n\n")
    }

    /// What the customer wears in the finished picture. One rule in the prompt: the app does not know or store anyone's
    /// gender, so the model picks from the photo (square neck for women, black round neck for men).
    public static let outfit = "a plain black top, chosen from the person in the photo. For a woman: a fitted plain black short-sleeve top with "
        + "a wide square neckline, its front edge straight and level a little below the collarbones, with clean square corners, wide "
        + "shoulders and full cover of the chest; not a round neck and not thin straps. For a man, or when unsure: a plain black "
        + "round-neck T-shirt. No logo, print or pocket"

    /// Step 2. Image 1 is the step-1 picture; a side view also sends the temple photo (on grey) so the logo is not redrawn.
    /// The colour of the person is not touched; only the scan's low-light noise goes.
    public static func studioStepPrompt(clearLens: Bool, templePhoto: Bool) -> String { [
        "Task: edit this photo. This is a photo edit, not a new image.",
        templePhoto ? "Image 1 is the photo to edit. Image 2 is the catalogue photo of the eyewear's temple arm: use it only to keep the arm and its logo right." : nil,
        "Change only two things: replace the background behind the person with a seamless pure white studio backdrop, "
        + "and replace the top they are wearing with \(outfit).",
        "Keep unchanged: the person exactly as photographed: the face and every facial feature, skin tone, skin "
        + "brightness and skin texture, expression, hair and its outline, any facial hair, ears, neck and jewellery; the eyewear exactly as "
        + "it is, with its frame, lenses, temple arms and every print on them; the head position and angle, the framing "
        + "and the camera angle; the light and shading on the face. Do not retouch, smooth, slim or restyle the person. "
        + "Do not change anything else.",
        "The only clean-up allowed: remove the camera's low-light grain and colour speckle. Do not change any colour, "
        + "brightness or contrast on the person.",
        clearLens ? clearLenses : nil,
    ].compactMap { $0 }.joined(separator: "\n\n") }

    // MARK: the two calls

    /// Makes one view. `base` is the customer's own photo for THIS view (JPEG or PNG data): the front photo for the
    /// front view, the left photo for the left view. Do not call this for a side view that has no photo of its
    /// own: turning the head is a new picture, not an edit (use the app's normal prompt for that view).
    /// `onStep1` is called with the eyewear-only picture as soon as it is ready, for a first preview.
    public static func make(
        client: MuseClient,
        base: Data,
        product: Product,
        isFront: Bool,
        nearTemple: String,
        angles: HeadAngles? = nil,
        lookingLeft: Bool = false,
        user: String? = nil,
        pid: String? = nil,
        pose: String? = nil,
        onStep1: (@Sendable (Data) async -> Void)? = nil
    ) async throws -> Result {
        guard let size = pixelSize(of: base) else { throw TryOnError("We couldn't read your photo. Scan again.") }
        let images = [dataURL(base), product.frontImage] + [product.threeQuarterImage].compactMap { $0 } + [product.templeImage]
        let prompt = editPrompt(product: product, isFront: isFront, nearTemple: nearTemple, angles: angles, lookingLeft: lookingLeft)

        let one = try await client.edit(prompt: prompt, images: images, model: .muse2, width: size.width, height: size.height,
                                        exactSize: true, user: user, pid: pid, pose: pose)
        await onStep1?(one.imageData)
        try Task.checkCancellation()
        let arm = isFront ? nil : onGrey(product.templeImage)
        let two = try await client.edit(prompt: studioStepPrompt(clearLens: !product.sunglasses, templePhoto: arm != nil),
                                        images: [dataURL(one.imageData)] + [arm].compactMap { $0 }, model: .muse2,
                                        width: size.width, height: size.height, exactSize: true, user: user, pid: pid, pose: pose)
        return Result(imageData: two.imageData, step1Data: one.imageData, requestIDs: [one.requestID, two.requestID],
                      usages: [one.usage, two.usage], prompt: prompt, width: size.width, height: size.height)
    }

    // MARK: the base photo

    /// A 2:3 head-and-shoulders crop around the face, `width` pixels wide (1024 x 1536). The edit keeps the base
    /// photo's framing, so the base must already have the shape of the finished picture: the app's square head
    /// crop would give a square try-on. `face` is the face box in the image's pixel space with the origin at the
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

    /// The temple photo with its white surround turned mid grey (data URL in, data URL out). Sent on white, it made
    /// the skin come out brighter. Nil when it cannot be read or has no white surround: then it is not sent.
    static func onGrey(_ url: String) -> String? {
        guard let comma = url.firstIndex(of: ","), url.hasPrefix("data:"),
              let data = Data(base64Encoded: String(url[url.index(after: comma)...]), options: .ignoreUnknownCharacters),
              let src = CGImageSourceCreateWithData(data as CFData, nil), let cg = CGImageSourceCreateImageAtIndex(src, 0, nil) else { return nil }
        let w = cg.width, h = cg.height
        guard w > 8, h > 8 else { return nil }
        var px = [UInt8](repeating: 255, count: w * h * 4)
        let out: CGImage? = px.withUnsafeMutableBytes { buf in
            guard let ctx = CGContext(data: buf.baseAddress, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                                      space: CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB(),
                                      bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return nil }
            ctx.setFillColor(red: 1, green: 1, blue: 1, alpha: 1)
            ctx.fill(CGRect(x: 0, y: 0, width: w, height: h))      // a see-through PNG gets the white surround too
            ctx.draw(cg, in: CGRect(x: 0, y: 0, width: w, height: h))
            let p = buf.bindMemory(to: UInt8.self)
            func white(_ i: Int) -> Bool { 299 * Int(p[i * 4]) + 587 * Int(p[i * 4 + 1]) + 114 * Int(p[i * 4 + 2]) > 235_000 }
            // only the white joined to the corner: a white print on the arm stays white
            let start = 2 * w + 2
            guard white(start) else { return nil }
            var seen = [Bool](repeating: false, count: w * h), stack = [start]
            seen[start] = true
            while let i = stack.popLast() {
                p[i * 4] = 114; p[i * 4 + 1] = 114; p[i * 4 + 2] = 114
                let x = i % w
                for n in [x > 0 ? i - 1 : -1, x < w - 1 ? i + 1 : -1, i - w, i + w] where n >= 0 && n < w * h && !seen[n] {
                    seen[n] = true
                    if white(n) { stack.append(n) }
                }
            }
            return ctx.makeImage()
        }
        let jpeg = NSMutableData()
        guard let out, let dst = CGImageDestinationCreateWithData(jpeg, "public.jpeg" as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(dst, out, [kCGImageDestinationLossyCompressionQuality: 0.95] as CFDictionary)
        return CGImageDestinationFinalize(dst) ? dataURL(jpeg as Data) : nil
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
