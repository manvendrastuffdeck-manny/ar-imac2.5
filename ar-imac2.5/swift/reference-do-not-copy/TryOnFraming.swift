import CoreGraphics
import Vision

/// ar-imac2.4: Vision check of how big the face sits in a generated picture, measured as the Try On slide shows it.
///
/// Why: MAI-Image 2.7 / 2.7 Flash always draw a tight head-and-shoulders close-up, whatever the prompt says about
/// framing. The slide fills its frame (`TryOnZoomView`, `fill`), so a picture whose shape differs from the slide
/// loses its sides. Measured on PID 301216 with `VNDetectFaceRectanglesRequest` (the detector `FacePrep.faces` uses):
///
///   picture                         face width / visible width on the 9:16 slide
///   MAI 2.7 / Flash asked for 2:3   0.83 to 0.88   ears and hair cut off
///   MAI 2.7 / Flash asked for 9:16  0.56 to 0.64   fine
///   GPT Image 2.5 / 2.6 (2:3)       0.60 to 0.66 of its own width
///
/// `TryOnRouter` now asks MAI for the slide's own ratio, which fixes the cause. This check is the guard behind it:
/// a picture that still comes back too close fails QC and is made once more (TryOnConfig.maxAttempts).
struct TryOnFraming: Codable, Equatable {
    /// Width of the largest face box over the width of the picture that is visible on the slide.
    var faceWidthShare: Double
    /// Space above the face box, as a share of the picture's height (the slide keeps the top of the picture).
    var headroom: Double

    static let warnShare = 0.72
    static let failShare = 0.80
    static let failHeadroom = 0.06

    /// Runs Vision: call off the main thread. `slide` is the slide's shape (TryOnConfig.imageWidth x imageHeight).
    static func measure(_ cg: CGImage, slide: (width: Int, height: Int)) -> TryOnFraming? {
        let req = VNDetectFaceRectanglesRequest()
        try? VNImageRequestHandler(cgImage: cg, options: [:]).perform([req])
        guard let box = (req.results ?? []).max(by: { $0.boundingBox.width * $0.boundingBox.height < $1.boundingBox.width * $1.boundingBox.height })?.boundingBox
        else { return nil }
        let W = Double(cg.width), H = Double(cg.height)
        let slideRatio = Double(slide.width) / Double(slide.height)
        // filled: a picture wider than the slide loses its sides; a taller one keeps its width and loses its bottom
        let visibleWidth = W / H > slideRatio ? H * slideRatio : W
        return TryOnFraming(faceWidthShare: ((Double(box.width) * W / visibleWidth) * 1000).rounded() / 1000,
                            headroom: ((1 - Double(box.maxY)) * 1000).rounded() / 1000)
    }

    /// Adds this check's warnings and failures to a QC report (call from `TryOnQC.check`).
    func apply(to r: inout QCReport) {
        if faceWidthShare >= Self.failShare { r.failures.append("face too close: the sides of the head are cut off") }
        else if faceWidthShare >= Self.warnShare { r.warnings.append("face is close in the frame") }
        if headroom < Self.failHeadroom { r.failures.append("top of the head is cut off") }
    }
}
