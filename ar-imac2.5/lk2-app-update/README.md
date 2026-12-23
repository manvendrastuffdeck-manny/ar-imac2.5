# LK2.0 app update: AR-iMac 2.5.4, for app build 13

Updated 23 December 2026. This brings the LK2.0 app to the same Muse Image 2 behaviour as our test phone. The patch file `lk2-muse-2.5.4-for-build13.patch` is **not in this repo**: it carries lines of the app's own private code and this repo is public, so it is sent to the app's developer directly.

## Why build 13 gives different pictures from the test phone

Build 13 (commit `641beeb` on `ios-v1.7`) already lists Muse Image 2, but it runs our **first** version from 18 December. The model name is the same; the way it is used is not.

| | Build 13 | Test phone (this update) |
| --- | --- | --- |
| Request | One call: make a new studio portrait | Two calls: add the eyewear to the customer's own photo, then change the backdrop and T-shirt |
| Prompt | The shared Try On prompt | The two prompts in `MuseTryOn.swift` |
| Photo Muse starts from | Square head crop, used as a loose reference | 2:3 tall scan photo (`<view>_tall.jpg`), kept as the base |
| Picture size | 1152 x 2048 | The base photo's own size, 1024 x 1536 |
| Head in the three views | Can differ in size and place | Same size and place |
| Result | The face is redrawn and looks retouched | The face, hair and expression hold |

The 2.5.3 patch was made for build 11 and **does not apply to build 13**, because both add `MuseClient.swift` and edit the same lines. Use 2.5.4.

## Apply it

```sh
cd <the LK2.0 app repo>
git checkout ios-v1.7          # commit 641beeb, build 13
git checkout -b muse-2.5.4
git apply --check /path/to/lk2-muse-2.5.4-for-build13.patch      # prints nothing when it fits
git apply /path/to/lk2-muse-2.5.4-for-build13.patch
```

If `ios-v1.7` has moved on since `641beeb`, use `git apply --3way` and resolve what it marks.

Then, in this order:

1. Check that `META_MUSE_API_KEY` is filled in `LK2/Resources/TryOn/TryOnSecrets.plist`.
2. Build and install.
3. Pick **Muse 2** in the model pill. A phone with a saved choice keeps its old one.
4. **Scan the face again.** Scans made with build 13 have no tall photos. With an old scan the app falls back to the square photo and the result comes back square.

No project file change is needed: the new Swift files are picked up on their own.

## Check that it is really the new route

- The picture is 1024 x 1536 with a white backdrop and a dark grey T-shirt, in the same pose as the scan photo.
- `tryon-usage.jsonl` has **two** lines per view with `backend: "meta"`. One line per view means the old route is still running.
- The try-on's `manifest.json` has a `recipe` ending in `+muse-edit2`, and each view's prompt starts with "Task: edit Image 1."

## Paste to your coding agent

```text
Our app is on ios-v1.7 build 13 and its Muse Image 2 results differ from the AR-iMac test phone. Read
ar-imac2.5/lk2-app-update/README.md in the ar-imac2.5 repo, then apply lk2-muse-2.5.4-for-build13.patch (I will give
you the file) on a new branch. Do not mix in the 2.5.3 patch or the older single-call .meta route in TryOnRouter.
Do not change the prompts in MuseTryOn.swift. Never commit API keys. Build for a device, then run the three checks in
"Check that it is really the new route" and tell me the result of each.
```

## What the patch contains

14 files, all under `LK2/Features/TryOn/` except the test PID list.

| Kind | Files |
| --- | --- |
| New | `MuseTryOn`, `TryOnSheet`, `TryOnLibrary`, `TryOnLibraryView`, `TryOnLibraryButton` |
| Changed | `MuseClient` (now Muse Image 2 only), `TryOnTypes`, `TryOnProvider`, `TryOnImages`, `TryOnStore`, `TryOnSlide`, `FaceCaptureSession`, `FaceCaptureView` |
| Data | `Resources/TryOn/tryon_pids.json` (169 test PIDs: id, brand, type, colour, shape, rim) |

Not touched: `ImageModelPicker`, the settings files, `TryOnPrompt`, `PromptPack`, `OpenAIClient`, `OpenRouterClient`, `StyleStore`, `FacePrep`, the widget, the project file.

## What is new since 2.5.1

1. **Product photos on the library sheet.** Each sheet has three rows: the customer's photos, the catalogue photos that were sent (front, three-quarter, temple side), the try-on pictures. The time is shown for every view.
2. **Muse Image 2 is the default model** on a fresh install (`ImageModel.fallback` and the Settings default). A phone with a saved choice keeps it.
3. **Side photos stay at a 30 degree turn** (`TryOnConfig.sideYaw`), the same scan experience as before. We tried 55 degrees for a near-profile on 22 December: the temple showed well, but the pose of the result was worse (we rate it 3 of 5 at 55 against 4 of 5 at 30), so it is back at 30. The pose line in the GPT and MAI prompt now reads the number from `sideYaw`; at 30 its text is the same as before.
4. **One frame for all three views.** The tall photo Muse edits used to be cut from each photo's own face box, so the head could be larger and off-centre in the side pictures. It is now cut around the tracked head (`MuseTryOn.tallCrop(_:head:)`, anchor and distance from ARKit in `FaceCaptureSession`): the same head size (every photo scaled as if taken from 36 cm), the head's middle on the centre line and 40% down, always exactly 1024 × 1536. The scan's distance window moved from 30–48 cm to 36–50 cm so the shoulders stay in. This distance change applies to every model; the square scan photos are still made the same way.
5. **Full record for test rounds.** Each library entry now also keeps the run's `manifest.json` (prompts, quality checks, timings, request ids), the scan's `scan.json` (turn angles, distance, face width), the square scan photos, the picture after the first Muse request (`step1_<view>.jpg`) and `device.json` (app build, phone model, system). Every view that ends, also a failed one with its error text, adds a line to `library/events.jsonl`. The share menu of an entry has "Share the full record (zip)" and the library menu has "Export everything (zip)"; one try-on is about 5 MB.
6. **Test PIDs.** A "Test PIDs" button in the library lists the 169 PIDs of our test set, searchable, and opens any other PID typed as a number. It opens the product through the app's own link (`lk2://product/<pid>`), so nothing new is fetched in a new way.

## What was checked

This patch, 23 December 2026, on build 13 (`641beeb`):

- It applies cleanly, and the patched app compiles (Release, unsigned, Xcode 27.3).
- Its try-on code is the same as the test phone's, except that the single-call path keeps build 13's resend after the app was in the background.

The same code on the test phone (iPhone 15 Pro, on top of build 11), 22 and 23 December 2026:

- 85 views were logged on the new route: 84 finished, 1 failed because the network connection was lost.
- Scans at the 30 degree turn with the one-frame crop gave 1024 x 1536 pictures in all three views.

Not checked:

- **The patched build 13 has not been run on a phone.** It was compiled only.
- GPT Image and MAI in the patched app.
- Style pictures with Muse picked.

Known limits: with one uploaded photo there is no side photo to edit, so the left and right views are new pictures by Muse on a grey wall. Skin can look harsher than in the scan; a softer second step is being tested and is not in this patch.
