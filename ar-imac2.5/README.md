# AR-iMac 2.5.6: Muse Image 2 edit route and a try-on library for LK2.0

For the **LK2.0** iOS developer and their coding agent. Updated 29 December 2026.

> **Update, 2.5.6 (29 December 2026): read [`lk2-app-update/`](lk2-app-update/) first.** App build 20 already has Parts A and B below. The update adds side views at 20 degrees with a level head, visible clear lenses, no low-light grain, the customer's own skin colour in every view, and a black top (square neck for women, round neck for men). It is one patch for build 20, sent to the app's developer directly. The steps below explain each part for an app that has none of it. Where they differ from the patch, the patch is right.

This push adds two things to the app:

1. **Muse Image 2 as a pickable image model**, using a two-step *edit* of the customer's own photo. This is the only Muse route we ship. It keeps the face and gives the right product.
2. **A try-on library.** Every finished try-on is kept on the phone as one sheet (the customer's photos on top, then the product's catalogue photos, then the try-on pictures), saved to the phone's Photos, and shown behind a new **Library** button.

GPT Image and MAI-Image keep their sizes and keys. Since 2.5.5 they also get the 20 degree side photos, the new clothing words and new cache folders (step A9). The default model on a fresh install becomes Muse Image 2.

> **Security notice:** never commit an API key (`META_MUSE_API_KEY`, `OPENROUTER_API_KEY`, `OPENAI_API_KEY`). Keep them in `TryOnSecrets.plist`, which git ignores.

---

## Quick install: paste to your coding agent

Paste this into Claude Code inside the LK2.0 iOS repo:

```text
Fetch the ar-imac2.5 repository (branch main, the link you were sent) and read ar-imac2.5/README.md in full.
Wire AR-iMac 2.5.6 into this LK2.0 iOS project by following its Part A (Muse Image 2 edit route) and Part B
(try-on library) step by step, then run the checks in Part C.

Rules:
1. Add the five new files from ar-imac2.5/swift/ to LK2/Features/TryOn/. Do NOT copy anything from
   ar-imac2.5/swift/reference-do-not-copy/: those are older copies of files this app already has in newer form.
2. Do not change PromptPack, OpenAIClient, OpenRouterClient, or StyleStore. In TryOnPrompt change only the clothing words
   (step A9). The only default that changes is the image model (step A4). Muse is one more choice in the existing model pill.
3. Keep the way the square scan photos are cropped exactly as it is. The tall scan photos in step A6 are extra files.
4. Do not change the wording of the prompts in MuseTryOn.swift. They were tested word for word.
5. Never commit API keys. Add META_MUSE_API_KEY only to the untracked TryOnSecrets.plist and to the example plist
   as an empty value.
6. Build for a device, then tell me what you changed file by file and what you could not check.
```

---

## What is in `swift/`

| File | What it is |
|---|---|
| [`MuseClient.swift`](swift/MuseClient.swift) | Meta Model API client, `POST https://api.meta.ai/v1/images/edits`, Muse Image 2 only. Tags images as `@ImageN`, asks for an exact pixel size, retries once on 429/5xx. |
| [`MuseTryOn.swift`](swift/MuseTryOn.swift) | **New.** The two-step edit: both prompts, the two calls, and the 2:3 base-photo crop. |
| [`TryOnSheet.swift`](swift/TryOnSheet.swift) | **New.** Draws the result sheet with Core Graphics. |
| [`TryOnLibrary.swift`](swift/TryOnLibrary.swift) | **New.** Stores the sheets and pictures on the phone and saves sheets to Photos. |
| [`TryOnLibraryView.swift`](swift/TryOnLibraryView.swift) | **New.** The library screen (SwiftUI). |
| `reference-do-not-copy/` | Older copies of `TryOnProvider`, `OpenAIClient`, `OpenRouterClient` and `TryOnFraming` from 2.4.1. The app's own files are newer. **Do not copy these.** |

The new files need `TryOnError` and `TryOnUsage`, which the app already has. They use no UIKit.

---

## Why the Muse route changed

Until 21 December our prompt asked Muse to "create a studio portrait" from loose reference photos. The frame came out right, but the face came back retouched.

Meta's Muse team advised three things: say **edit, not generate**; keep the face photo as the **preserved base**; and use the product photos only as the **reference for the eyewear**, so the model does not re-compose all inputs. The app now does that, in two requests per view:

| Step | Images sent | What it changes |
|---|---|---|
| 1 | The customer's own photo for this view, then the catalogue photos (front, three-quarter, temple) | Adds the eyewear. Everything else in the photo stays. |
| 2 | The step 1 picture; on side views also the temple photo, on grey | White studio backdrop and a black top, and the camera's low-light grain removed. Nothing else. |

Two more rules make this work:

- **The output size is the base photo's own size.** The model then has nothing to re-compose. So the base photo must already have the shape of the finished picture: a 2:3 head-and-shoulders crop, 1024 × 1536.
- **One request does one job.** Asking for the eyewear, backdrop and T-shirt in a single request redrew the front face in our test.
- **The pose is corrected in step 1, never in step 2** (2.5.5). In step 2 the same words also changed the skin colour.
- **The skin colour is copied back after step 2, on the phone** (2.5.6). Step 2 made the skin redder by a different amount in each view, whatever the prompt said. `MuseTryOn.make` does this itself (`holdSkin`), so there is nothing to wire.

Checked on 22 December, with the first wording, on 10 products and 2 faces, 39 pictures: the face held in every picture, and there was one product defect (a far lens drawn as a wire outline on one side view). This was judged by eye on contact sheets, not scored.

| | Muse Image 2, edit route |
|---|---|
| Cost | $0.02 a view (2 calls), $0.06 for front, left and right |
| Time | about 15–19 s a view |
| Picture size | 1024 × 1536 |

---

## Part A. Muse Image 2 edit route

The app's structure this was written against is LK2 `main` at iOS v1.7 (`TryOnImages.make`, the `ImageModel` pill, `TryOnStore.run`).

### A1. Files

Copy `MuseClient.swift` and `MuseTryOn.swift` into `LK2/Features/TryOn/`. The Xcode project uses synchronised folders, so they join the target by being there.

### A2. Key

Add `META_MUSE_API_KEY` to `LK2/Resources/TryOn/TryOnSecrets.plist` (untracked) and, with an empty value, to `Config/TryOnSecrets.example.plist`.

In `TryOnTypes.swift`, `TryOnConfig`:

```swift
/// Meta Model API key for Muse Image 2 (AR-iMac 2.5.1).
static let museKey: String = secret("META_MUSE_API_KEY")
static var usesMuse: Bool { if case .meta = backend { return true }; return false }
```

Change `imageKeyPresent` so Muse checks its own key:

```swift
static var imageKeyPresent: Bool {
    if usesMuse { return !museKey.isEmpty }
    return usesOpenRouter ? !openRouterKey.isEmpty : !openAIKey.isEmpty
}
```

In `TryOnError.noKey`, add the Muse message ("Try-on isn't connected yet. Add the Meta key to TryOnSecrets.plist and rebuild.") when `TryOnConfig.usesMuse`.

### A3. The backend enum (`TryOnProvider.swift`, the app's own file)

Add one case to `TryOnImageBackend`, and its lines in `id` and `displayName`:

```swift
case meta(model: MuseModel)
public static let muse2 = TryOnImageBackend.meta(model: .muse2)
// id:          case .meta(let model): return "meta:\(model.rawValue)"
// displayName: case .meta(let model): return "Meta (\(model.displayName))"
```

`TryOnRouter.edit` switches over the backend, so it needs a `.meta` case to compile. Muse does not go through the router:

```swift
case .meta:
    throw TryOnError("Muse Image 2 runs through TryOnImages, not TryOnRouter.")
```

In `TryOnConfig.model` add `case .meta(let m): return m.rawValue`. The model id is part of every cache key, so Muse pictures get their own folders.

### A4. The model pill (`ImageModelPicker.swift`)

Add Muse as a fourth choice and make it the default: in `fallback`, the last `return .mai27` becomes `return .muse2`, and in `Settings.bundle/Root.plist` the `imageModel` `DefaultValue` becomes `Muse-2`. A phone that already has a saved choice keeps it.

```swift
case muse2 = "Muse-2"
// backend: case .muse2: return .muse2
// title:   case .muse2: return "Muse Image 2"
// tag:     case .muse2: return "Muse 2"
```

Add the same choice to `LK2/Resources/Settings.bundle/Root.plist` under `imageModel`: title `Muse Image 2`, value `Muse-2`.

### A5. `TryOnImages.swift`

Add two things.

**(a) A `.meta` case in `make`.** This is the plain single call. It serves the Style tab and any side view that has no photo of its own (see A7). Use the same background-task and resend protection as the MAI case:

```swift
case .meta(let museModel):
    let key = TryOnConfig.museKey
    guard !key.isEmpty else { throw TryOnError.noKey }
    let w = size?.width ?? TryOnConfig.imageWidth, h = size?.height ?? TryOnConfig.imageHeight
    let bg = AppLife.shared.beginTask()
    defer { AppLife.shared.endTask(bg) }
    let out = try await MuseClient(key: key).edit(prompt: prompt, images: images, model: museModel,
                                                  width: w, height: h, user: user, pid: pid, pose: pose)
    await usageLog.record(out.usage)
    return (out.imageData, out.requestID)
```

**(b) A new function for the two-step edit:**

```swift
/// Muse Image 2, two-step edit of the customer's own photo (AR-iMac 2.5.1). `base` is the photo for this view.
@MainActor
static func museTryOn(step: TryOnConfig.KeyStep, base: Data, product: MuseTryOn.Product, pose: TryOnPose,
                      angles: MuseTryOn.HeadAngles?, pid: String) async throws -> MuseTryOn.Result {
    let key = TryOnConfig.museKey
    guard !key.isEmpty else { throw TryOnError.noKey }
    let bg = AppLife.shared.beginTask()
    defer { AppLife.shared.endTask(bg) }
    let out = try await MuseTryOn.make(client: MuseClient(key: key), base: base, product: product,
                                       isFront: pose == .front, nearTemple: pose.nearTemple,
                                       angles: angles, lookingLeft: pose == .left,
                                       user: userTag(step), pid: pid, pose: pose.rawValue)
    for u in out.usages { await usageLog.record(u) }
    return out
}
```

### A6. Tall scan photos (`FaceCaptureSession.swift`, `TryOnStore.swift`)

The edit keeps the base photo's framing, and the app's scan photos are square head crops. A square base gives a square try-on. So the scan also saves a 2:3 crop of the same camera frame, as an extra file.

1. In `FaceCaptureSession`, at **both** places that call `FacePrep.headCrop(cg, face: f.rect)`, also make `MuseTryOn.tallCrop(cg, face: f.rect)` from the same `cg` and the same face box. Keep it beside the square crop, for example in `tallCrops: [TryOnPose: CGImage]`.
2. In `TryOnFiles`, add `static func scanPhotoTall(_ pose: TryOnPose) -> URL { scanDir.appendingPathComponent("\(pose.rawValue)_tall.jpg") }`.
3. Give `TryOnStore.saveScan` an extra `tall: [TryOnPose: CGImage] = [:]` argument and write each one with `FacePrep.jpeg` to `scanPhotoTall(pose)`. Pass `session.tallCrops` from `FaceCaptureView`.

**Do not change the square crops.** GPT Image, MAI, the capture screen and Style all use them.

A scan made before this build has no tall photos. For it, use the square photo as the base: the try-on works but comes back square. Scan again to get 2:3.

### A7. `TryOnStore.run`

Where the picture is made today (`TryOnImages.make(step:prompt:images:pid:pose:)` inside the attempt loop), take the Muse edit route when Muse is picked **and this view has its own photo**:

```swift
let museEdit = TryOnConfig.usesMuse && scan.has(pose)      // the front view always has its photo
```

When `museEdit` is true:

```swift
let baseURL = FileManager.default.fileExists(atPath: TryOnFiles.scanPhotoTall(pose).path)
    ? TryOnFiles.scanPhotoTall(pose) : TryOnFiles.scanPhoto(pose)
guard let base = try? Data(contentsOf: baseURL) else { throw TryOnError.noScan }
// catalogue photos as data URIs, the same data the roles loop already loads
let product = MuseTryOn.Product(
    eyewear: info.eyewear, lens: info.lens, temple: info.temple, templeMM: info.templeMM,
    frameWidthMM: info.frameWidthMM, sunglasses: info.sunglasses, lensFromPhoto: false,
    frontImage: frontURI, threeQuarterImage: threeQuarterURI, templeImage: templeURI)
// how the head sat in this photo (step A9); nil for an uploaded photo
let m = scan.metrics, k = pose.rawValue
let angles = m.yaw[k].map { MuseTryOn.HeadAngles(yaw: $0, pitch: m.pitch?[k], roll: m.roll?[k]) }
let out = try await TryOnImages.museTryOn(step: .init(pose), base: base, product: product, pose: pose, angles: angles, pid: pid)
requestIDs.append(contentsOf: out.requestIDs)
png = out.imageData
```

- Keep the temple gate: no temple photo, no call.
- Keep `lensFromPhoto: false`. That is the wording our test bench used for every result above, so the app sends the same prompt. Do not pass `TryOnConfig.lensFromPhoto` here.
- Store `out.prompt` as the manifest entry's prompt, and the roles as the base photo's role followed by the product roles.
- The QC step, the retry loop, the cache file and the manifest stay as they are. A retry costs two more calls.
- Optional: write `out.step1Data` next to the picture as `<pose>_step1.jpg`. It shows which step caused a change.

When `museEdit` is false (a side view from a front-only upload), leave the existing path alone. It reaches Muse through the `.meta` case in `make`. That picture is a new portrait, not an edit: turning a head cannot be an edit.

In `TryOnConfig.recipe`, add `"+muse-edit4"` when `usesMuse`, so a later prompt change can retire these pictures by changing the word.

### A8. Style tab

Style shares the model pill. With Muse picked, Style's own calls go through the `.meta` case in `make`, with Style's prompts and sizes. That path builds and answers, but **Style has not been tested on Muse**. If its pictures are poor, hide the Muse choice in Style rather than changing Style's prompts.

### A9. Pose lock and clothing (2.5.5)

Muse keeps the angle of the photo it edits, so the pose is fixed at the scan:

1. In `TryOnConfig`: `sideYaw = 20`, `yawTolerance = 5`, `pitchLimit = 9`, `rollLimit = 6`, all in degrees. In `FaceCaptureSession`, fire the shutter only inside these limits.
2. In `FaceMetrics`, add optional `pitch` and `roll` dictionaries beside `yaw`, and fill them at each capture. Yaw is positive to the person's own left, pitch is positive with the chin up.
3. Pass the angles to `museTryOn` (A5b and A7). `MuseTryOn` adds a correction to step 1 only when a photo is outside its limits, for example a scan made before this update.
4. In `TryOnQC`, fail a side view whose Vision yaw proxy is above 0.32.
5. In `TryOnPrompt`, replace "plain dark grey crew-neck T-shirt" in both shot lines with `wearing \(MuseTryOn.outfit)`. Change the first part of `TryOnConfig.recipe` as well, so older pictures are not reused.

`MuseTryOn.outfit` is the only place that decides the clothing. It is words only: no clothing picture is sent, and the app stores nobody's gender.

---

## Part B. Try-on library

### B1. Files

Copy `TryOnSheet.swift`, `TryOnLibrary.swift` and `TryOnLibraryView.swift` into `LK2/Features/TryOn/`.

### B2. Record each finished view (`TryOnStore.run`)

Right after the view is marked `.done`, for **every model**, not only Muse:

```swift
let job = self.job(pid)
var inputs: [String: URL] = [:], outputs: [String: URL] = [:]
for p in TryOnPose.allCases {
    let tall = TryOnFiles.scanPhotoTall(p), square = TryOnFiles.scanPhoto(p)
    if FileManager.default.fileExists(atPath: tall.path) { inputs[p.rawValue] = tall }
    else if FileManager.default.fileExists(atPath: square.path) { inputs[p.rawValue] = square }
    if let f = job.state(p).file { outputs[p.rawValue] = f }
}
// the catalogue photos exactly as they were sent (TryOnCatalog.reference keeps them in this folder)
var products: [String: URL] = [:]
for v in TryOnProductInfo.View.allCases {
    let f = TryOnFiles.root.appendingPathComponent("catalog/\(pid)_\(v.rawValue).v2.jpg")
    if FileManager.default.fileExists(atPath: f.path) { products[v.rawValue] = f }
}
let (title, model, scanID, stillWorking) = (product.name, TryOnConfig.model, scan.id, job.isWorking)
Task.detached(priority: .utility) {
    await TryOnLibrary.shared.record(pid: pid, title: title, model: model, scanID: scanID, inputs: inputs,
                                     outputs: outputs, products: products, seconds: [pose.rawValue: entry.seconds],
                                     saveToPhotos: !stillWorking)
}
```

Use whatever the product's display name is for `title`. `seconds` may carry only this view; pass all three if they are to hand.

What happens:

- The library keeps **one entry per scan, product and model**. Its sheet is drawn again each time another view of that try-on finishes.
- The sheet goes to Photos when no other view of that try-on is still being made, and only if it shows more views than the sheet already saved. A try-on whose side views are opened later puts a second, fuller sheet in Photos.
- Saving asks for add-only Photos access the first time. `NSPhotoLibraryAddUsageDescription` is already in the project.

### B3. The Library button

Add a **Library** button that presents `TryOnLibraryView()` in a sheet. Suggested places: beside the model pill on the Try On slide (`TryOnSlide`, bottom leading overlay) and in the Style header beside the same pill. Style it like the pill, and keep a 44 pt tap area.

```swift
.sheet(isPresented: $showLibrary) { TryOnLibraryView() }
```

The screen has: a grid of sheets, newest first; a full-screen view with pinch and double-tap zoom; Save to Photos; Share (the sheet plus the six separate pictures); Delete; Delete all; and a switch for saving sheets to Photos automatically.

The screen uses plain system styling. Restyle it with the app's fonts and colours.

### B4. What the sheet looks like

- Header: product name, PID, model, date, scan id, how many views are done.
- Row 1, "YOUR PHOTOS": the front, left and right photos the customer took.
- Row 2, "PRODUCT · PID": the catalogue photos that were sent (front, three-quarter, temple side), in square cells. Left out when no product photos are passed.
- Row 3, "TRY-ON": the try-on picture for each, with the seconds it took.
- Photo and try-on cells are 1024 × 1536 and nothing is cropped. The sheet is about 3216 × 4828 px and about 2 MB, so it can be zoomed to check skin and the temple print.

### B5. Where it is stored, and privacy

`Application Support/TryOn/library/<scan>_<pid>_<model>/` holds `sheet.jpg`, `photo_<view>.jpg`, `product_<view>.jpg`, `tryon_<view>.jpg` and `entry.json`. The folder is kept out of device backups.

The library is a folder of its own, so a new scan does **not** clear it. This is on purpose for testing: results from several scans can be compared. It also means face photos stay on the phone after the scan is deleted. **This is for internal test builds.** Decide before a public release whether customers get a library, and if they do, clear it in `deleteScan`.

---

## Part C. Checks before you hand the build over

Must still be true:

1. With GPT Image or MAI picked, a try-on makes the same request as before, except for the clothing words and the side photos' angle (step A9).
2. A fresh install starts on Muse Image 2; a phone with a saved model choice keeps it.
3. The square scan photos are cropped and sized as they were.

Muse, on a phone with a fresh scan:

4. Pick **Muse 2** in the pill and make a front view. The picture is 1024 × 1536 and shows the same face, hair and expression as the scan photo, with a white backdrop and a black top: square neck for a woman, round neck for a man.
5. Open the left and right views. Each shows a small turn, about 20 degrees, with the head level and both lenses visible.
6. `tryon-usage.jsonl` has two lines per view with `backend: "meta"` and `costUSD: 0.01`.
7. Remove the Meta key and try again: the app shows the "not connected" message and makes no call.

Library:

8. After step 4, the Library button shows one entry with a sheet that has the front column filled.
9. After step 5, the same entry's sheet has all three columns, and Photos has a sheet with three views.
10. Make a try-on with MAI on the same product: it appears as a second entry.
11. Take a new scan: the earlier entries are still in the library.

---

## What was checked, and what was not

The 2.5.5 and 2.5.6 checks are in [`lk2-app-update/`](lk2-app-update/). The list below is from 22 December, before these changes.

Checked on a Mac, 22 December 2026:

- The five new files compile in Swift 5 and Swift 6 mode (macOS 14 target, with stand-ins for `TryOnError` and `TryOnConfig`).
- `MuseTryOn`'s two prompts are identical, character for character, to the ones our test bench used for the results above.
- A live two-step call through `MuseTryOn.make` returned a 1024 × 1536 picture in 14.7 s.
- `TryOnLibrary.record` wrote an entry, the six pictures and a 3216 × 3668 sheet, and drew the sheet again when two more views were added.
- The whole wiring (parts A and B, with the product row and the Muse default) was built into the app at its `main` of 22 December and run on an iPhone: one Muse try-on of three views finished, with tall scan photos, two requests per view and a sheet in the library. The product row was drawn on a Mac from that run's files (3216 × 4828 sheet); the build that has it is installed but had not made a sheet on the phone yet.

Not checked:

- Saving the sheet to Photos, and the library screen's zoom, share and delete, were not checked on the phone.
- GPT Image and MAI were not run again in the patched build.
- Style pictures on Muse.

Known limits:

- A side view made from a front-only upload is not an edit, so the face can still change there.
- The frame's size on the face is the model's guess. The prompt gives the catalogue width in mm, but nothing measures the face, so the picture is not a fit check.
- About 1 picture in 40 had a product defect in our check. There is no automatic re-check of the product yet.
