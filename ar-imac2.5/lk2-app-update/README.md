# LK2.0 app update: AR-iMac 2.5.6, for app build 20

Updated 29 December 2026. For the LK2.0 iOS developer and their coding agent. This goes on top of **build 20** (commit `72e3a9f` on `ios-v2.0`), which already has the two-step Muse route, the new scan and the library.

The patch file `lk2-muse-2.5.6-for-build20.patch` is **not in this repo**: it carries lines of the app's own private code and this repo is public. It is sent to the app's developer directly.

## What it fixes

| Seen in testing | Cause | Change |
| --- | --- | --- |
| Side views turned too far, some with a raised chin or a lean | Muse keeps the angle of the scan photo. The scan asked for 30 degrees and accepted up to 37. Measured on two testers' side photos: 25 to 36 degrees, one with the chin up about 13 degrees | The scan takes side photos at **20 degrees** (15 to 25) with the head level. An older photo that is off is corrected in step 1 of the edit |
| Clear lenses looked missing, like an empty rim | Clear glass on a pure white backdrop has nothing to reflect | Both prompts ask for visible glass: a faint reflection and a thin bright edge. Eyeglasses only |
| Grain on the skin and backdrop | The scan was taken in dim light, and the edit made its noise about twice as strong | Step 2 removes low-light grain and colour speckle. It may not change any colour, brightness or contrast on the person |
| Logo on the temple arm redrawn in step 2 | Step 2 saw only the step 1 picture | On side views, step 2 also gets the temple photo, placed on mid grey |
| Skin redder than in the scan, by a different amount in each view | Step 2 recolours the skin even when the prompt forbids it. Strength of the skin colour on one scan: 24 in the photos and after step 1, then 30, 26 and 29 after step 2 | After step 2 the app copies the skin colour back from the customer's own photo (`MuseTryOn.holdSkin`). It runs on the phone, with no extra call |
| Grey T-shirt for everyone | Fixed wording | Women: black top with a wide square neck. Men, or when unsure: black round-neck T-shirt |

**The clothing rule is only words in the prompt** (`MuseTryOn.outfit`). No clothing picture is sent, and the app does not ask for, guess or store anyone's gender: the image model chooses from the photo.

**There is no colour grading.** Asking for a new pose or new light in step 2 changed the skin colour, so the pose is corrected in step 1, while the room is still in the picture.

**How the skin colour is held.** `holdSkin` measures the colour difference on the face, smooths it, and moves only that. It does not bring back pixels, grain or the room. Clothes in the photo do not tint the neck, and tinted lenses keep their colour. If no face is found, the picture is left as it is.

## Apply it

```sh
cd <the LK2.0 app repo>
git checkout ios-v2.0          # commit 72e3a9f, build 20
git checkout -b muse-2.5.6
git apply --check /path/to/lk2-muse-2.5.6-for-build20.patch      # prints nothing when it fits
git apply /path/to/lk2-muse-2.5.6-for-build20.patch
```

If `ios-v2.0` has moved on since `72e3a9f`, use `git apply --3way` and resolve what it marks.

Then, in this order:

1. Check that `META_MUSE_API_KEY` is filled in `LK2/Resources/TryOn/TryOnSecrets.plist`.
2. Build and install.
3. Pick **Muse 2** in the model pill. A phone with a saved choice keeps its old one.
4. **Scan the face again, in good light.** The 20 degree side photos only exist after a new scan. With an old scan the app corrects the pose, but the result is less exact: 23 to 29 degrees in our test.

Pictures made before this update are made again, because the recipe name changed.

## Check that it works

- In a new scan, the side photos are taken at a small turn. Both eyes and both lenses are fully visible.
- The picture is 1024 x 1536, white backdrop, black top: square neck for a woman, round neck for a man.
- The skin has the same colour as in the scan photo, in all three views.
- `manifest.json` has a `recipe` that starts with `ar-imac2.3.p2` and ends with `+muse-edit4`.
- `tryon-usage.jsonl` has two lines per view with `backend: "meta"`.

## Paste to your coding agent

```text
Our app is on ios-v2.0 build 20. Read ar-imac2.5/lk2-app-update/README.md in the ar-imac2.5 repo, then apply
lk2-muse-2.5.6-for-build20.patch (I will give you the file) on a new branch. Do not change the prompts in
MuseTryOn.swift. Never commit API keys. Build for a device, then run the checks in "Check that it works" and tell me
the result of each.
```

## What the patch changes

Eight files in `LK2/Features/TryOn/`. No new files and no project file change.

| File | Change |
| --- | --- |
| `MuseTryOn` | Pose correction, lens wording, clothing rule, step 2 clean-up, skin colour hold, temple photo on grey in step 2. The same file is in [`../swift/`](../swift/MuseTryOn.swift) |
| `TryOnTypes` | `sideYaw` 30 to 20, tolerance 5; chin limit 9 and lean limit 6 degrees; new recipe name; the scan stores chin and lean angles |
| `FaceCaptureSession` | The shutter uses those limits and records the angles |
| `TryOnImages`, `TryOnStore` | Pass the scan's angles to the edit |
| `TryOnQC` | A side view that is turned too far fails the check and is tried once more |
| `TryOnPrompt` | Clothing words for GPT Image, MAI and one-photo side views |
| `FaceCaptureView` | A comment |

**This also reaches GPT Image and MAI:** they get the 20 degree side photos, the new clothing words and new cache folders.

## What was checked

29 December 2026:

- The patch applies to a clean `72e3a9f`, and the patched app compiles (Release, unsigned).
- **Skin colour:** 37 earlier try-ons from 13 scans and 50 customer photos, before and after, checked by eye. On the 50, the average colour gap to the photo went from 10.0 to 0.5.
- **A new 20 degree scan:** six live pictures of one person with two products through the final Swift code. Skin colour within about 2 points of the photo in all six.
- **Pose, lens, grain and logo:** nine live pictures through the Swift code, from older scans at 26 to 38 degrees. All nine passed by eye. Side views came out at 23 to 29 degrees.
- **Clothing:** step 2 on the front photos of 50 people, 25 women and 25 men. All 50 got the right top.

Not checked:

- New 20 degree scans of more than one person.
- GPT Image and MAI with the new clothing words and the new angle.
- Side views from one uploaded photo.

Known limits:

- The skin now looks as it does in the photo, so a dark or badly lit photo gives a dark face on the white backdrop. Scan in good light.
- Things held in the hand, such as a phone, can stay in the picture.
- The scan still accepts dim light (from 250 lumens). A brighter room gives a cleaner picture.

## Older builds

Build 13 (`641beeb`) and build 11 need the earlier changes first. The simplest way is to move to build 20 and then apply this patch.
