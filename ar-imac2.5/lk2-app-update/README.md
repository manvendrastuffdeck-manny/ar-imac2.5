# LK2.0 app update: AR-iMac 2.5.3 as one patch

Everything in this repo's 2.5.1 guide, plus the fixes and test-round features added while testing on a phone, as a single patch that applies to the LK2.0 app. The patch file `lk2-muse-2.5.3.patch` is **not in this repo**: it carries lines of the app's own private code and this repo is public, so it is sent to the app's developer directly. This page says how to apply it and what it does; the parent README explains why each part exists.

## Apply it

The patch is made against the app's `main` at commit `e20f1c5` ("Merge branch 'ios-v1.7' into 'main'"), build 11.

```sh
cd <the LK2.0 app repo>
git checkout -b muse-2.5.3
git apply --check /path/to/lk2-muse-2.5.3.patch      # prints nothing when it fits
git apply /path/to/lk2-muse-2.5.3.patch
```

If your working copy is ahead of that commit and the check fails, apply with `git apply --3way` and resolve what it marks, or follow the steps in the parent README by hand and take the new changes from "What is new" below. The six new Swift files are also in this repo's `swift/` folder, identical to the ones in the patch.

Then add the key: `META_MUSE_API_KEY` in `LK2/Resources/TryOn/TryOnSecrets.plist` (the patch only adds an empty entry to the example file). No project file change is needed: the app's folders are synchronized, so the six new Swift files are picked up on their own.

## What the patch contains

17 files, all under `LK2/Features/TryOn/` except the two settings files and the test PID list.

| Kind | Files |
| --- | --- |
| New | `MuseClient`, `MuseTryOn`, `TryOnSheet`, `TryOnLibrary`, `TryOnLibraryView`, `TryOnLibraryButton` |
| Changed | `TryOnTypes`, `TryOnProvider`, `ImageModelPicker`, `TryOnImages`, `TryOnStore`, `TryOnSlide`, `FaceCaptureSession`, `FaceCaptureView` |
| Settings | `Resources/Settings.bundle/Root.plist`, `Config/TryOnSecrets.example.plist` |
| Data | `Resources/TryOn/tryon_pids.json` (169 test PIDs: id, brand, type, colour, shape, rim) |

Not touched: `TryOnPrompt`, `PromptPack`, `OpenAIClient`, `OpenRouterClient`, `StyleStore`, `FacePrep`, the widget, the project file.

## What is new since 2.5.1

1. **Product photos on the library sheet.** Each sheet has three rows: the customer's photos, the catalogue photos that were sent (front, three-quarter, temple side), the try-on pictures. The time is shown for every view.
2. **Muse Image 2 is the default model** on a fresh install (`ImageModel.fallback` and the Settings default). A phone with a saved choice keeps it.
3. **Side photos stay at a 30 degree turn** (`TryOnConfig.sideYaw`), the same scan experience as before. We tried 55 degrees for a near-profile on 22 December: the temple showed well, but the pose of the result was worse (we rate it 3 of 5 at 55 against 4 of 5 at 30), so it is back at 30. The pose line in the GPT and MAI prompt now reads the number from `sideYaw`; at 30 its text is the same as before.
4. **One frame for all three views.** The tall photo Muse edits used to be cut from each photo's own face box, so the head could be larger and off-centre in the side pictures. It is now cut around the tracked head (`MuseTryOn.tallCrop(_:head:)`, anchor and distance from ARKit in `FaceCaptureSession`): the same head size (every photo scaled as if taken from 36 cm), the head's middle on the centre line and 40% down, always exactly 1024 × 1536. The scan's distance window moved from 30–48 cm to 36–50 cm so the shoulders stay in. This distance change applies to every model; the square scan photos are still made the same way.
5. **Full record for test rounds.** Each library entry now also keeps the run's `manifest.json` (prompts, quality checks, timings, request ids), the scan's `scan.json` (turn angles, distance, face width), the square scan photos, the picture after the first Muse request (`step1_<view>.jpg`) and `device.json` (app build, phone model, system). Every view that ends, also a failed one with its error text, adds a line to `library/events.jsonl`. The share menu of an entry has "Share the full record (zip)" and the library menu has "Export everything (zip)"; one try-on is about 5 MB.
6. **Test PIDs.** A "Test PIDs" button in the library lists the 169 PIDs of our test set, searchable, and opens any other PID typed as a number. It opens the product through the app's own link (`lk2://product/<pid>`), so nothing new is fetched in a new way.

## What was checked

On an iPhone 15 Pro, 22 December 2026, on top of `e20f1c5`:

- The app with this exact patch builds (Release, Xcode 27.3) and installs.
- Muse try-ons ran on four products, ten views in all: two requests per view, 12.8 to 19.5 s per view (16.8 s on average), the app's own quality check passed first time, the sheet was written to the library with the product row. These ran on earlier states of the patch (side turn at 30 and at 55).
- The one-frame crop (point 4) was run on the phone once, at a 52 degree turn: all three photos came out at 1024 × 1536 with the head the same size and in the same place, and so did the three try-ons (checked by eye on the sheet).
- The full record and the zip export (point 5) were run on a Mac with the phone's real files: the entry held all files, the event log had its lines, both zips opened.
- `git apply --check` passes on a clean checkout of `e20f1c5`.

Not checked:

- A try-on with points 3 and 4 together (30 degree turn with the one-frame crop) on the phone.
- Points 5 and 6 on the phone: the export buttons, the share sheet, and opening a PID from the Test PIDs list.
- GPT Image and MAI in the patched app.
- Saving the sheet to Photos, and the library's zoom and delete.
- Style pictures with Muse picked.
