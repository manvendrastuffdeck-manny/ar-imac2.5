# LK2.0 app update: AR-iMac 2.5.11, for app build 20

Updated 31 December 2026. For the LK2.0 iOS developer and their coding agent. This goes on top of **build 20** (commit `72e3a9f` on `ios-v2.0`), which already has the two-step Muse route, the new scan and the library.

The patch file `lk2-2.5.11-for-build20.patch` is **not in this repo**: it carries the app's own private code and this repo is public. It is sent to the app's developer directly.

**This replaces the 2.5.10 patch.** It holds all of 2.5.10 plus the changes below. If 2.5.10 was applied, start again from a clean `72e3a9f`.

## New in 2.5.11

| Change | What the customer sees | Where |
| --- | --- | --- |
| **Muse finish** | Smoother skin with no grain, a little warmer and lighter, a touch of colour on the cheeks. Close to the look of the Ideogram pictures. The face, marks, eyes, brows and the eyewear are not touched | `MuseTryOn.finish`, run on the phone after the skin colour hold. No extra call, no prompt words |
| **Mirror screen** | Before the scan, the live camera in a lit mirror. Nothing is taken until the customer taps **I'm ready** | `FaceCaptureView`, `FaceCaptureSession` (`Phase.mirror`) |
| **Slower scan** | The face must stay still for 1 second before each photo, then 1 second before the next instruction (was 0.2 s and 0.3 s, which took the photos before people were set) | `FaceCaptureSession.holdTime`, `nextPoseDelay` |
| **1,000-product catalogue** | 1,000 products with detailed temples lead the listings, all sizes shown. The "Test PIDs" list in the library is removed | `plp.json`, `LK2/Resources/Products/`, `PLPModel`, `TryOnLibraryView` |
| **DUX Ideogram 4.6** | A fourth choice in the model pill: our fine-tuned Ideogram workflow on a hosted endpoint. Try On only | `DUXClient` (new), `TryOnProvider`, `ImageModelPicker`, `TryOnImages`, `Settings.bundle`. Its key goes in `TryOnSecrets.plist`, under the name the example plist shows |

Muse pictures made before this update are made again once, because the recipe name changed to `+muse-studio5`.

### How the Muse finish works

Pure pixel work on the phone, about 0.3 to 0.6 s per picture. No model call.

1. **Where:** only the face and neck skin. Vision finds the face outline; the area is the jaw line, a curve over the forehead and the neck under the chin. Eyes and brows are cut out, and only warm, skin-like pixels count. Hair is left alone.
2. **Eyewear protected:** every pixel the eyewear step changed (frame, lenses, temples) is found by comparing the picture before and after that step, and is left exactly as it is.
3. **Grain:** fine and medium skin noise is taken down (`Finish.fine` 0.8, `Finish.mid` 0.5). Larger shapes, moles and marks stay.
4. **Colour:** skin lightness up by up to 4 points (less on light skin), red up by 25%, yellow up by 6%, and a soft blush on each cheek.

All numbers are in `MuseTryOn.Finish`. `Finish.on = false` turns it off.

**Measured on 18 pictures from 6 people** (Muse 2.5.10 before, with the finish after, the Ideogram pictures as the target):

| Skin, median | Before | After | Ideogram |
| --- | --- | --- | --- |
| Lightness (L) | 55.5 | 58.2 | 59.8 |
| Red (a) | 12.5 | 15.0 | 17.0 |
| Yellow (b) | 20.0 | 21.0 | 22.0 |
| Fine grain | 0.192 | 0.140 | 0.121 |
| Texture | 0.209 | 0.185 | 0.166 |

- **Face match** to the person's own photo (ArcFace): 0.684 before, 0.681 after. The biggest drop on one picture was 0.057, and it was still clearly the same person.
- **Eyewear:** inside the eyewear area the pictures change no more than saving the same JPEG again does.

## Apply it

```sh
cd <the LK2.0 app repo>
git checkout ios-v2.0          # commit 72e3a9f, build 20
git checkout -b lk2-2.5.11
git apply --check /path/to/lk2-2.5.11-for-build20.patch      # prints nothing when it fits
git apply /path/to/lk2-2.5.11-for-build20.patch
git diff --stat                                                   # 18 files changed; git status also lists the new product photos
```

If `ios-v2.0` has moved on since `72e3a9f`, use `git apply --3way` and resolve what it marks.

Then, in this order:

1. Check that `META_MUSE_API_KEY` is filled in `LK2/Resources/TryOn/TryOnSecrets.plist`, and the DUX key if DUX is used.
2. Build and install.
3. Pick **Muse 2** (or **DUX Ideogram 4.6**) in the model pill. A phone with a saved choice keeps its old one.
4. **Scan the face again.** A new scan gives the still photos. An older scan also works: its studio pictures are made when the first product is opened.

Pictures made before this update are made again, because the recipe name changed.

## Check that it works

After applying the patch:

```sh
grep -c "muse-studio5" LK2/Features/TryOn/TryOnTypes.swift                  # 1
grep -c "func finish(picture" LK2/Features/TryOn/MuseTryOn.swift            # 1
grep -c "holdTime = 1.0, nextPoseDelay = 1.0" LK2/Features/TryOn/FaceCaptureSession.swift   # 1
diff LK2/Features/TryOn/MuseTryOn.swift <ar-imac2.5 repo>/ar-imac2.5/swift/MuseTryOn.swift    # prints nothing
```

On the phone:

- Opening the scan shows the mirror screen with the live camera. Nothing is taken until **I'm ready** is tapped.
- Each scan photo waits about 1 second of holding still.
- With Muse 2 picked, the skin in a try-on has no visible grain and is not pale. Eyes, brows, marks and the eyewear look as before.
- `manifest.json` has a `recipe` that ends with `+muse-studio5`.
- The listing starts with the 1,000 temple-detail products.
- With the DUX key filled in, **DUX Ideogram 4.6** in the model pill makes three views.

The 2.5.10 checks below still hold, with `studio5` in place of `studio4`.

### 2.5.10 checks

```sh
grep -c "muse-studio4" LK2/Features/TryOn/TryOnTypes.swift                  # 1
grep -c "Draw nothing of the" LK2/Features/TryOn/MuseTryOn.swift            # 1
grep -c "from the hinge to the tip" LK2/Features/TryOn/MuseTryOn.swift      # 0
diff LK2/Features/TryOn/MuseTryOn.swift <ar-imac2.5 repo>/ar-imac2.5/swift/MuseTryOn.swift    # prints nothing
```

On the phone, with Muse 2 picked:

- After a new scan, the scan folder gets `front_studio3.jpg`, `left_studio3.jpg` and `right_studio3.jpg` within about 20 seconds: the customer on a white backdrop in a dark grey top, without eyewear.
- `scan.json` has `metrics.photo` with a value like `still 3024x4032` for each view. `video ...` means the camera gave no still in time.
- A try-on picture is 1024 x 1536: white backdrop, dark grey top, square neck for a woman, round neck for a man.
- The front view looks straight at the camera. Each side view is turned about 20 degrees, with the head upright and both eyes visible.
- In the side views the temple arm stops at the top of the ear. Nothing of the eyewear lies across the ear.
- The skin has the same colour in all three views.
- `manifest.json` has a `recipe` that starts with `ar-imac2.3.p2` and ends with `+muse-studio4`.
- `tryon-usage.jsonl` gets three lines with `backend: "meta"` after the scan (more when a studio picture was tried again), then one line per view.

## Paste to your coding agent

```text
Our app is on ios-v2.0 build 20 (72e3a9f). Read ar-imac2.5/lk2-app-update/README.md in the ar-imac2.5 repo, then apply
lk2-2.5.11-for-build20.patch (I will give you the file) on a new branch from a clean 72e3a9f. Do not change the
prompts in MuseTryOn.swift. Never commit API keys. Build for a device, then run the checks in "Check that it works"
and tell me the result of each.
```

## The 2.5.10 part: what changed

Build 20 edits the scan photo twice: eyewear first, then the white backdrop and the top. Its faces look real, so its prompts are kept. The update runs the same two edits in the other order and adds a pose lock.

| Step | When | Images sent | What it changes |
| --- | --- | --- | --- |
| Studio picture | Once per scan and view, started right after the scan | This view's scan photo | White backdrop, dark grey top, the locked pose. No eyewear |
| Eyewear | Once per product and view | The studio picture, then the catalogue photos (front, three-quarter, temple) | Adds the eyewear. Nothing else |

So a product needs one call per view, about 10 seconds, when the studio picture is already there.

### What it fixes

| Seen in testing | Cause | Change |
| --- | --- | --- |
| Side views turned too far, some with a lean or a raised chin | Muse keeps the angle of the photo it edits | The studio step sets the pose in words: front straight, sides at about 20 degrees, head upright. When face tracking measured a turn under 14 or over 25.5 degrees, one more sentence says so |
| The end of the temple arm drawn across the outside of the ear | The eyewear prompt asked for the arm "from the hinge to the tip", so the model drew the tip, in about 1 of 6 side views | Side views no longer name the tip. The arm is copied "from the hinge to the ear", and one line says the rest is behind the ear |
| The scan made people tilt the phone and wait | The scan only fired inside narrow angle limits | Wide limits: front within 12 degrees, sides from 12 to 38, chin 20, lean 15, a 0.2 s hold. The finished pose now comes from the prompt, not from the scan |
| Smear and grain on the skin | The scan photo was a video frame, which is smeared in room light | The scan takes a full still from the camera when one arrives in time (3024 x 4032 on the test phone). The video frames are the fallback |
| Skin colour different in each view | Each edit recolours the skin a little, by a different amount | On the phone, with no extra call: every studio picture takes the skin colour of the front scan photo (`matchSkin`), and it is copied back after the eyewear step (`holdSkin`) |
| The same grey crew-neck for everyone | Fixed wording | A dark grey top: a wide square neckline for a woman, a round neck for a man |

**The top stays dark grey.** With a black top the face came out less natural.

**Keep the prompts short.** The 2.5.5 to 2.5.8 test builds added lens and grain wording, long pose and skin lists, new framing, new light and a black top. With those the model redrew the face and the pictures looked made up. All of it is removed. Do not add it back.

**The clothing rule is only words in the prompt** (`MuseTryOn.outfit`). No clothing picture is sent, and the app does not ask for, guess or store anyone's gender: the image model chooses from the photo.

## What the 2.5.10 part of the patch changes

The 2.5.11 part is in the table at the top. It adds `DUXClient.swift` and the product photos; the project file is unchanged (the folders are synced groups). `MuseClient` and `TryOnPrompt` stay as they are in build 20.

| File | Change |
| --- | --- |
| `MuseTryOn` | Rewritten: the studio step with the top and the pose, the eyewear step with the ear wording, and the two skin colour functions. The same file is in [`../swift/`](../swift/MuseTryOn.swift) |
| `TryOnStore` | Makes and keeps the three studio pictures of a scan. A try-on is one eyewear call on the studio picture |
| `TryOnImages` | `museTryOn` becomes `muse { }`: the key, the background time, the usage log, and one resend when the phone was locked during a call |
| `TryOnTypes` | `sideYaw` 30 to 20, the scan limits, the new recipe name. The scan stores chin and lean angles and where each photo came from |
| `FaceCaptureSession` | The wide limits, the shorter hold, the full still photo |
| `FacePrep` | `still(_:like:)` turns and cuts the camera still so it shows what the video frame shows |
| `TryOnQC` | A side view that is turned too far fails the check and is tried once more |
| `TryOnSlide` | The waiting text says "Usually under a minute" |
| `FaceCaptureView` | A comment |

**This also reaches GPT Image and MAI.** They get the new scan photos, their prompt asks for a 20 degree turn instead of 30, and their pictures are made again once. Their other wording is unchanged.

## What was checked

31 December 2026 (2.5.11):

- The patch applies to a clean `72e3a9f`, and gives the exact tree that was built (Release) for an iPhone.
- The finish was run through the app's Swift code on 18 pictures (table above), and the before and after pictures were compared by eye at full size.

Not checked for 2.5.11: the finish on Style pictures, and a scan in very low light.

29 December 2026 (2.5.10):

- The patch applies to a clean `72e3a9f`, and the patched app compiles (Release, unsigned).
- **Prompts:** the app's front-view eyewear prompt is build 20's, word for word. The side-view prompt differs only by the ear wording.
- **Pose, top and skin:** 45 live pictures from 15 saved scans through the app's Swift code. Front views were within about 5 degrees of straight. Side views were turned 12 to 34 degrees, 21 in the middle; 44 of 45 were inside the app's limit. All 15 people got the right top (5 women, 10 men). The skin colour gap between a person's three views was 1 to 5 points with the hold, and 4 to 10 without it.
- **Temple arm over the ear:** judged by eye on crops of the ear. Old wording: 3 of 17 side views. New wording: 0 of 78 (one scan 38 times, ten other people 40 times).
- **On an iPhone:** 2.5.10 was built and installed, and its pictures were accepted after a check by eye.

Not checked:

- A side view made from a front-only upload. The studio step then has to turn the head.
- GPT Image and MAI in the patched build.
- Style pictures on Muse.

Known limits:

- **The ear fix is wording, so it cannot be a guarantee.** There is no automatic check for an arm drawn on the ear. One was tried and dropped: it could not tell a thick temple arm from the fault.
- A coloured temple tip is hidden in side views, because the arm ends at the ear.
- Clear lenses on the white backdrop can look like an empty rim. The wording that made the glass visible was removed with the rest.
- The skin looks as it does in the photo, so a dark photo gives a dark face. Scan in good light.
- In the 45 pictures, one kept a decoration from the room behind the person, one changed tied-back hair, and one head leaned slightly.
- A product opened right after the scan waits for the studio picture, about 10 seconds more.

## Older builds

Build 13 (`641beeb`) and build 11 need the earlier changes first. The simplest way is to move to build 20 and then apply this patch.
