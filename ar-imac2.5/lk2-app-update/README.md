# LK2.0 app update: AR-iMac 2.5.2 as one patch

Everything in this repo's 2.5.1 guide, plus three fixes found while testing on a phone, as a single patch that applies to the LK2.0 app. The patch file `lk2-muse-2.5.2.patch` is **not in this repo**: it carries lines of the app's own private code and this repo is public, so it is sent to the app's developer directly. This page says how to apply it and what it does; the parent README explains why each part exists.

## Apply it

The patch is made against the app's `main` at commit `e20f1c5` ("Merge branch 'ios-v1.7' into 'main'"), build 11.

```sh
cd <the LK2.0 app repo>
git checkout -b muse-2.5.2
git apply --check /path/to/lk2-muse-2.5.2.patch      # prints nothing when it fits
git apply /path/to/lk2-muse-2.5.2.patch
```

If your working copy is ahead of that commit and the check fails, apply with `git apply --3way` and resolve what it marks, or follow the steps in the parent README by hand and take the new changes from "What is new" below. The six new Swift files are also in this repo's `swift/` folder, identical to the ones in the patch.

Then add the key: `META_MUSE_API_KEY` in `LK2/Resources/TryOn/TryOnSecrets.plist` (the patch only adds an empty entry to the example file). No project file change is needed: the app's folders are synchronized, so the six new Swift files are picked up on their own.

## What the patch contains

16 files, all under `LK2/Features/TryOn/` except the two settings files.

| Kind | Files |
| --- | --- |
| New | `MuseClient`, `MuseTryOn`, `TryOnSheet`, `TryOnLibrary`, `TryOnLibraryView`, `TryOnLibraryButton` |
| Changed | `TryOnTypes`, `TryOnProvider`, `ImageModelPicker`, `TryOnImages`, `TryOnStore`, `TryOnSlide`, `FaceCaptureSession`, `FaceCaptureView` |
| Settings | `Resources/Settings.bundle/Root.plist`, `Config/TryOnSecrets.example.plist` |

Not touched: `TryOnPrompt`, `PromptPack`, `OpenAIClient`, `OpenRouterClient`, `StyleStore`, `FacePrep`, the widget, the project file.

## What is new since 2.5.1

1. **Product photos on the library sheet.** Each sheet has three rows: the customer's photos, the catalogue photos that were sent (front, three-quarter, temple side), the try-on pictures. The time is shown for every view.
2. **Muse Image 2 is the default model** on a fresh install (`ImageModel.fallback` and the Settings default). A phone with a saved choice keeps it.
3. **Side photos at a 55 degree turn**, up from 30 (`TryOnConfig.sideYaw`). At 30 the capture fired on a small turn and the side pictures were not side views. A full 90 is not possible hands-free: the face camera stops following the face a little past 60. The pose line in the GPT and MAI prompt reads the same number, so its text now says 55 too.
4. **One frame for all three views.** The tall photo Muse edits used to be cut from each photo's own face box, so the head was larger and off-centre in the side pictures. It is now cut around the tracked head (`MuseTryOn.tallCrop(_:head:)`, anchor and distance from ARKit in `FaceCaptureSession`): the same head size (every photo scaled as if taken from 36 cm), the head's middle on the centre line and 40% down, always exactly 1024 × 1536. The scan's distance window moved from 30–48 cm to 36–50 cm so the shoulders stay in.

Points 3 and 4 change the scan for every model, not only Muse: GPT and MAI also get side photos at 55 degrees, and everyone is asked to hold the phone at 36 cm or more. The square scan photos are still made the same way.

## What was checked

On an iPhone 15 Pro, 22 December 2026, with this exact patch on top of `e20f1c5`:

- The app builds (Release, Xcode 27.3) and installs.
- Muse try-ons ran on three products, three views each: two requests per view, about 13 to 19 s per view, the app's own quality check passed first time, the sheet was written to the library with the product row.
- The 55 degree turn was measured by the scan at 55 and 59 degrees, and the product stayed correct in the side views.
- `git apply --check` passes on a clean checkout of `e20f1c5`.

Not checked:

- A try-on after point 4 (the one-frame crop) was installed. It builds and runs; whether the head lands exactly where intended in the side views still needs a look, and the two position numbers in `FaceCaptureSession` (`0.01, -0.05`) may need a small adjustment.
- GPT Image and MAI in the patched app, including with the 55 degree side photos.
- Saving the sheet to Photos, and the library's zoom, share and delete.
- Style pictures with Muse picked.
