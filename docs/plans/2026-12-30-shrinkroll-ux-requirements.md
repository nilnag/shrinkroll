# Shrinkroll — Phase 2 App-Level UX Requirements

- **App:** `Shrinkroll` (`nilnag/shrinkroll`)
- **Platforms:** iOS 17+ and iPadOS 17+ (`SWIFT_VERSION = 6.0`, strict complete concurrency)
- **Business & Privacy Contract:** Paid upfront `$0.99` · Zero subscriptions or StoreKit purchase code · `GNU AGPL-3.0` app source (`LICENSE`) · App Store `Data Not Collected` (`PrivacyInfo.xcprivacy`)
- **Companion Product Record:** [`PRODUCT.md`](../../PRODUCT.md)
- **Studio Governance:** Nil Nag Cross-Studio Design Charter (endorsed studio brand model and operating principles `P-01`–`P-12`)

## Problem & Goal

iPhone and iPad owners hit two recurring camera-roll problems:
1. **Upload size walls:** Messaging apps and email servers reject 4K videos above strict decimal `10 MB` or `25 MB` limits.
2. **Full local storage:** Multi-gigabyte 4K videos, oversized 48 MP / RAW+JPEG still photos, near-duplicate bursts of shots, and months of forgotten screenshots fill device storage.

Most existing App Store storage cleaners charge `$7.99/week` subscriptions, bundle ad and analytics SDKs, upload personal media to remote servers, or delete original media before proving that the compressed copy plays cleanly with sound and metadata intact.

**Goal:** Lock the complete Phase 2 UX requirements for **Shrinkroll** v1 across iOS 17+ and iPadOS 17+—including the user-approved **Two Explicit Video Intents** (`Share Copy` vs. `Save & Free Space`), stakes-calibrated fail-closed approvals, atomic crash and interruption recovery, honest decimal/pending storage accounting, and the standardized 6-item Nil Nag **Settings & Trust** anatomy—so Phase 3 visual systems and SwiftUI alignment can execute with zero ambiguity.

## Scope

### In Scope for v1 (`iOS 17+` & `iPadOS 17+`)

1. **Two Explicit Video Compression Intents (`Sources/ShrinkrollApp/Views/VideosTabView.swift`):**
   - **Share Copy (`Approved for v1, not yet built — Phase 3`)** (`Chat 10 MB` and `Email 25 MB` decimal caps where `1 MB = 1,000,000 bytes`): Compress to a temporary local file using `92%` safety headroom and a `150 kbps` minimum video bitrate floor (`Sources/ShrinkrollCore/BitrateCalculator.swift`), default external-share copies to **strip GPS location (`Location removed`)** with a visible 1-tap toggle for **`Location included`**, display `"Location removed"` or `"Location included"` clearly before opening the Share Sheet, verify playability, audio, decimal byte-cap compliance, and that the temporary file's GPS metadata state matches the user's choice, open the native iOS/iPadOS **Share Sheet** while leaving the original video **untouched** in Apple Photos, keep the verified temp copy on an inline `"Ready to share"` surface (`Share Again` / `Done (Discard Temp Copy)`) if the Share Sheet is cancelled or a target fails, and purge the temporary file cleanly on completed share, **Done**, or app termination.
   - **Save & Free Space** (`Balanced 1080p`, `Max Save 720p`, `Chat 10 MB`, `Email 25 MB`): Encode locally, save the new copy to Apple Photos, re-fetch the saved `PHAsset` locally (`isNetworkAccessAllowed = false`), pass every fail-closed check in `Sources/ShrinkrollCore/PostSaveVerifier.swift`, and only then present **Move Original to Recently Deleted** vs. **Keep Both** (defaulting to **Keep Both** for trimmed clips, with a Critical-tier second explicit confirmation dialog scheduled in Phase 3 to close the current warning-banner-only prototype gap in `CompressionSheetsView.swift`).
2. **Large Photos Compressor (`Sources/ShrinkrollApp/Views/PhotosTabView.swift` → `Large Photos`):**
   - Downsample still photos larger than `2560 px` on the longest edge to `2560 px` max (`Sources/ShrinkrollApp/Services/PhotoCompressionEngine.swift`), prefer HEIC with JPEG fallback, disclose upfront that HDR gain maps are not carried over into re-encoded still photos, enforce `0 < outputBytes < originalBytes`, and run the same post-save verification gate before offering original removal.
3. **Similar & Screenshots Sweeper (`Sources/ShrinkrollApp/Views/PhotosTabView.swift` → `Similar`):**
   - On-device `Vision` feature-print clustering (`VNGenerateImageFeaturePrintRequest` + `Sources/ShrinkrollCore/SimilarityClusterer.swift`) that pre-selects a deterministic sharpest/largest **Keeper** (Laplacian sharpness estimate + pixel dimensions), supports a 1-tap **`Keep This One`** keeper override on any photo in the group (*baseline prototype gap: `PhotosTabView.swift` currently renders only `Queue N Duplicate(s)` with no button or tap action on group photos, and `SimilarPhotoGroup.keeperID` is a constant in `MediaModels.swift`; scheduled in Phase 3*), filters old screenshots, and blocks queuing every item in a group simultaneously.
4. **Month-by-Month Swipe Triage (`Sources/ShrinkrollApp/Views/PhotosTabView.swift` → `Triage`):**
   - Month-grouped review (`Sources/ShrinkrollCore/SwipeTriageModel.swift`) supporting horizontal swipe gestures (left = Queue for `Recently Deleted`, right = Keep) paired with explicit `44×44pt` **Keep**, **Queue**, and **Undo** buttons sharing the exact same state machine for complete VoiceOver and motor-accessibility parity.
5. **Standardized 6-Item Nil Nag Settings & Trust Screen (`Sources/ShrinkrollApp/Views/SettingsTrustTabView.swift`):**
   - Pending vs. Confirmed savings ledger, HEVC/H.264 default codec, Preserve GPS toggle, plus all six studio-mandated trust rows.
6. **Adaptive iPadOS 17+ & Native Apple HIG Accessibility Floor:**
   - Readable multi-column/grid adaptation on iPadOS 17+, `SF Pro` Dynamic Type up to `AX5`, `44×44pt` minimum touch targets, Light + Dark + Increase Contrast semantic tokens, Reduce Motion, and `Localizable.xcstrings`.

### Out of Scope / Non-Goals for v1

- **Delicate special media re-encoding:** Slow-Motion (`videoHighFrameRate`), Cinematic (`videoCinematic`), Spatial video (`spatialMedia` / MV-HEVC), Live Photos (`photoLive`), Burst stacks (`representsBurst == true`), and Hidden items (`isHidden == true`) are never flattened or re-encoded in v1; they display calm non-destructive **`Skipped in v1`** badges (`Sources/ShrinkrollCore/MediaEligibility.swift`).
- **macOS Catalyst or native Mac target:** Deferred post-v1 so v1 ships focused iOS 17+ and iPadOS 17+ hardware QA.
- **Unattended background video encoding:** iOS suspends long `AVAssetWriter` jobs in the background; backgrounding cancels cleanly, sweeps partial temp files, and marks items `.interruptedForRestart`.
- **Accounts, cloud servers, analytics, ads, subscriptions, or StoreKit purchase flows:** Permanently excluded (`Tests/test_hygiene.py`).

## User Model & Operating Contexts

### Modality Choice

**Native iOS / iPadOS Touch GUI (`Operate` mode).** Users must inspect side-by-side playable video and photo previews, compare decimal byte reductions, adjust trim handles when a long video exceeds a strict upload cap, and approve destructive library actions with visual verification. VoiceOver and Switch Control users operate the exact same workflows through explicit `44×44pt` button controls rather than gesture-only cards.

### Personas & Core Jobs

| Persona | Trigger Situation | Primary Job | Success Criteria |
| :--- | :--- | :--- | :--- |
| **1. Upload-Blocked Sender** *(Primary)* | Recorded a 45-second 4K clip (`180 MB`) and hits a `10 MB` chat limit or `25 MB` email attachment limit while trying to send it right now. | Produce a verified, playable file under `10,000,000` or `25,000,000` decimal bytes with GPS stripped by default and hand it directly to the system Share Sheet without altering the original clip in Photos. | Chooses **Share Copy** → picks `Chat 10 MB` or `Email 25 MB` (sees `"Location removed"` by default, trims inline if needed) → shares immediately → original stays untouched in Photos and temp file purges cleanly on completion or **Done**. |
| **2. Storage-Full Device Owner** *(Primary)* | Sees `"iPhone Storage Almost Full"` with only a few hundred megabytes free and multi-gigabyte 4K videos dominating storage. | Shrink the largest local videos and oversized still photos safely, verify the replacements play with sound and metadata intact, and move originals to iOS's 30-day `Recently Deleted` album. | Chooses **Save & Free Space** → reviews largest-first list in decimal `MB`/`GB` → previews verified copy → moves original to `Recently Deleted` with clear guidance to empty `Recently Deleted` to reclaim disk space. |
| **3. Offline Privacy-First Declutterer** *(Secondary)* | Cleaning months of screenshots, travel photo duplicates, and 48 MP shots on a plane, under Limited Photo Library access, or with iCloud `"Optimize iPhone Storage"` turned on. | Sweep screenshots and near-duplicate groups offline without silent cellular downloads, hidden cloud uploads, or flattened Live/Spatial media. | Uses Month-by-Month Triage and Similar clustering 100% offline; cloud-only items stay badged `In iCloud — size unknown` until explicitly tapped; GPS can be preserved or stripped per user choice. |

### Environmental & Hardware Constraints

- **Low free storage (`< 500 MB`):** Device may lack room to hold a temporary encoded file plus a newly saved Photos copy alongside the original. `FreeSpaceGuard` must check capacity before work begins.
- **Thermal load & Low Power Mode:** Multi-minute 4K HEVC encodes warm the device and can fail if the screen auto-locks. Active foreground encoding holds `UIApplication.shared.isIdleTimerDisabled = true` and displays calm pacing banners when `ProcessInfo.processInfo.thermalState` is `.serious`/`.critical` or `isLowPowerModeEnabled` is true.
- **Mixed local and iCloud Photos libraries:** Devices with `"Optimize iPhone Storage"` keep thumbnails locally while full video resources live in iCloud. Shrinkroll must never trigger surprise cellular downloads while scanning.
- **One-handed iPhone vs. landscape iPadOS:** Triage buttons and preset controls must sit comfortably within thumb reach on iPhone portrait while expanding cleanly to readable multi-column layouts on 11-inch and 13-inch iPads.

## Information Architecture & Core Flows

### Top-Level Navigation (`Sources/ShrinkrollApp/ShrinkrollApp.swift`)

Shrinkroll uses a standard native 3-tab structure (`TabView` on compact width; adaptive sidebar/multi-column layout on regular width iPadOS 17+):

1. **`Videos` (`film.stack`) — Default landing tab:** Largest-first video list, **Share Copy** vs. **Save & Free Space** intent selector (Phase 3 UI deliverable), preset controls, active encode progress/queue card, and recovery banners.
2. **`Photos` (`photo.on.rectangle.angled`):** Segmented control switching across **`Triage`** (month-by-month swipe + button review), **`Similar`** (`Vision` near-duplicate clusters + screenshot filter), and **`Large Photos`** (`2560 px` still-photo compressor).
3. **`Settings & Trust` (`gearshape`):** Pending vs. Confirmed savings ledger, default video codec (`HEVC` vs. `H.264`), `Preserve GPS / Location Metadata` default toggle for `Save & Free Space` library saves (`Share Copy` always defaults to `Location removed` with a 1-tap inline override), and the standardized 6-item Nil Nag trust list.

### Core Flow A — Video Intent 1: `Share Copy` (`Chat 10 MB` / `Email 25 MB` — Phase 3 Deliverable)

```mermaid
flowchart TD
    A["Select Video on Videos Tab"] --> B["Intent: Share Copy (Chat 10 MB or Email 25 MB; Default: Location removed)"]
    B --> C{"Already <= Cap & No Codec / GPS Strip Needed?"}
    C -- "Yes" --> H["Verify Playable + GPS State Matches Choice -> Show Location Status & Open Native Share Sheet"]
    C -- "No" --> D{"FreeSpaceGuard & BitrateCalculator"}
    D -- ".cannotFit (below 150 kbps floor)" --> E["Trim to Fit (<= maxDurationSeconds), Switch to Email 25 MB, or Cancel (Never Balanced 1080p)"]
    D -- ".fit" --> F["Pre-Encode Notice Only if Output Format Alters HDR / Spatial Audio"]
    E --> F
    F --> G["Encode Temp File & Verify Playable + Audio + <= targetCapBytes + GPS State Matches Choice (1x 0.85x Retry)"]
    G -- "Compliant" --> I["Show 'Location removed' / 'Location included' & Open Native iOS Share Sheet"]
    G -- ".exceededCap or Failure" --> J["Fail Closed: Plain Error + Trim Shorter / Switch to Email 25 MB / Cancel"]
    I -- "Share Completed" --> K["Purge Temp File & Leave Original Untouched in Photos"]
    I -- "Cancelled or Target Failed" --> L["Inline 'Ready to share' Card: Share Again or Done (Discard Temp Copy)"]
```

- **Key UX rules for `Share Copy`:**
  - Restricted to the two upload-cap presets (`Chat 10 MB = 10,000,000 bytes`, `Email 25 MB = 25,000,000 bytes`) and single-video selection so the Share Sheet opens predictably for the chosen clip.
  - **Zero Photos library writes and zero delete prompts:** The original `PHAsset` is never modified or offered for `Recently Deleted`, `SavingsLedger` is unchanged, and `.cannotFit` inside `Share Copy` never offers `Switch to Balanced 1080p`.
  - **Privacy-safe GPS default (`Location removed`):** External-share copies default to **stripping GPS location (`Location removed`)** regardless of the library `Preserve GPS` preference, with a visible 1-tap toggle if the user explicitly wants **`Location included`**. Shrinkroll always displays **`"Location removed"`** or **`"Location included"`** clearly before opening the Share Sheet, verifies in pre-share checks that the temporary file's GPS metadata state matches the user's choice (stripping coordinates and location atoms when `Location removed`, while keeping GPS intact on the Photos original), and fails closed if unexpected location data remains.
  - **Non-punishing Share Sheet dismissal & clean temp lifecycle:** When `UIActivityViewController` completes (`completed == true`), Shrinkroll purges the temporary file immediately. If the user cancels the Share Sheet (`completed == false`) or a share target fails, Shrinkroll keeps the verified temporary copy available on an inline **`"Ready to share"`** surface offering **`Share Again`** or **`Done (Discard Temp Copy)`** so accidental dismissal never forces re-encoding, and purges the temp file cleanly on **`Done`**, starting another encode, app termination, or next-launch `AppSystemHelpers.sweepAbandonedTempFiles()`.

### Core Flow B — Video Intent 2: `Save & Free Space` (`Balanced 1080p`, `Max Save`, `10 MB`, `25 MB`)

```mermaid
flowchart TD
    A["Select 1 or More Local Videos"] --> B["Intent: Save & Free Space (Balanced 1080p, Max Save, 10 MB, 25 MB)"]
    B --> C{"FreeSpaceGuard + Eligibility + Bitrate Check"}
    C -- ".cannotFit" --> D["Inline Trim Sheet (<= maxDurationSeconds) or 1-Tap Switch to Balanced 1080p"]
    C -- "Notable Media Warning" --> E["Pre-Encode Confirmation Sheet (HDR->SDR, Spatial Mixdown, Edited Bake-In)"]
    C -- "Clean Fit" --> F["Persist Queue Record & Encode via VideoCompressionEngine"]
    D --> E
    E --> F
    F --> G["Save to Apple Photos + Record Attempt UUID in PlaceholderJournalStore"]
    G --> H["Re-Fetch Saved PHAsset Locally (isNetworkAccessAllowed = false) & Run PostSaveVerifier"]
    H -- "Failed Any Check" --> I["Defective-Copy Sheet: Delete Defective Copy Only (Original Untouched)"]
    H -- "Passed (VerifiedSaveReceipt)" --> J["Post-Save Verification Sheet: Side-by-Side Preview + Verified Checklist"]
    J --> K{"Was Video Trimmed?"}
    K -- "No (Full Duration)" --> L["Offer Move Original to Recently Deleted (30-Day + iCloud Warning) or Keep Both"]
    K -- "Yes (Trimmed)" --> M["Default to Keep Both; Require Critical 2nd Confirmation Dialog Before Deleting Original"]
```

- **Baseline prototype gap (Trimmed Video Critical Confirmation):** `Sources/ShrinkrollApp/Views/CompressionSheetsView.swift` (`PostSaveVerificationSheet`) currently makes **`Keep Both (Recommended)`** the primary button and renders a warning banner (`CalmBannerView`), but tapping **`Move Original to Recently Deleted`** invokes `acceptVerifiedDelete(for:)` directly without a second confirmation dialog. Adding this Critical-tier second explicit confirmation dialog (plus unit test coverage) is a mandatory **Phase 3 Step 2** deliverable.

### Core Flow C — Photos Suite (`Triage`, `Similar`, `Large Photos`)

1. **Month-by-Month Triage (`Triage`):**
   - Groups non-hidden local photos by `YYYY-MM` (`monthKey`), displaying month item counts and known byte totals.
   - Users review one large photo preview at a time using either swipe gestures or three large `44×44pt` action buttons (`Undo`, `Queue`, `Keep`).
   - Queuing an item stages it locally in `SwipeTriageModel` without mutating Apple Photos until the user explicitly taps **`Review & Move N Queued to Recently Deleted`**, which enforces `validateTriageCommit` (preventing complete wipeout of any similar group) and displays the iCloud cross-device deletion warning.
2. **Similar & Screenshots (`Similar`):**
   - Runs `VNGenerateImageFeaturePrintRequest` locally (`PhotoCompressionEngine.computeFeaturePrint`) and clusters shots via `SimilarityClusterer`.
   - Pre-selects one **`Keeper`** badge per cluster using deterministic sharpest/largest scoring (`computeSharpnessEstimate` + pixel count). Tapping **`Keep This One`** on any sibling immediately swaps the keeper and marks the previous keeper unqueued unless manually queued (*baseline prototype gap: `PhotosTabView.swift` currently renders only `Queue N Duplicate(s)` with no button or tap action on group photos, and `SimilarPhotoGroup.keeperID` is a constant in `MediaModels.swift`; added with state-update unit tests in Phase 3*).
   - Provides a 1-tap filter to isolate screenshots (`PHAssetMediaSubtype.photoScreenshot`) for rapid bulk cleanup.
3. **Large Photos (`Large Photos`):**
   - Lists local still photos sorted largest-first, showing pixel dimensions and decimal `MB`.
   - Single or batch selection presents the `2560 px` resize + HDR gain-map disclosure (plus RAW+JPEG or Edited warnings when applicable), compresses via `PhotoCompressionEngine`, verifies via `ImageIntegrityVerifier` and `PostSaveVerifier`, and presents the verified post-save review before any original moves to `Recently Deleted`.

### iPadOS 17+ Adaptive Layout Contract

- **Regular horizontal size class (`iPadOS 17+`):**
  - Constrain list cards, settings forms, and onboarding callouts to readable column widths (`readableContentGuide` / centered max-width containers or 2–3 column adaptive `LazyVGrid` media grids) rather than stretching single-column phone rows edge-to-edge across 13-inch displays.
  - Present Pre-Encode Confirmation, Trim, Side-by-Side Preview, and Post-Save Verification in spacious centered form/page sheets with side-by-side (`HStack`) original-vs-saved comparison panes when horizontal space permits, stacking vertically (`VStack`) in compact Slide Over or Accessibility Dynamic Type sizes (`AX1`–`AX5`).
  - Maintain full hardware keyboard and trackpad pointer hover compatibility across buttons, segmented controls, and sheet dismissal.

## Design & Decisions

| Decision Area | Locked Choice | Rationale & Code Anchor |
| :--- | :--- | :--- |
| **Dual Video Intents** | Explicit **`Share Copy`** (`Chat 10 MB`, `Email 25 MB`) vs. **`Save & Free Space`** (`Balanced 1080p`, `Max Save 720p`, `Chat 10 MB`, `Email 25 MB`) selector on `Videos`. | Eliminates accidental library clutter or unwanted delete prompts when a user only needs a temporary compressed attachment for chat/email, while keeping full verify-before-delete protection for space reclamation. |
| **Strict Decimal Byte Math** | `1 KB = 1,000 B`, `1 MB = 1,000,000 B`, `1 GB = 1,000,000,000 B` (`DecimalByteFormatter`), `92%` safety headroom, `64–96 kbps` AAC audio, `150,000 bps` video floor, single `0.85×` VBR retry. | Upload servers enforce decimal `10,000,000` and `25,000,000` byte ceilings; binary `MiB` (`1,048,576 B`) causes silent upload rejections (`Sources/ShrinkrollCore/BitrateCalculator.swift`). |
| **Public PhotoKit APIs Only** | Detect cloud status via `isNetworkAccessAllowed = false` + `PHImageResultIsInCloudKey`. Read local sizes via `URLResourceValues.fileSize` on iOS 17–26 (and public `PHAssetResource.dataSize` when `#available(iOS 27, *)`). | Zero private KVC `value(forKey:)` calls (`locallyAvailable`, `fileSize`), complying with App Review Guideline 2.5.1 and enforced by `Tests/test_hygiene.py`. |
| **Unforgeable Post-Save Receipt** | `BatchQueueStateMachine` rejects direct transitions to `.readyForDeletePrompt`; only `PostSaveVerifier.verify` can mint a `VerifiedSaveReceipt` on a re-fetched local `PHAsset`. | Makes offering original deletion structurally impossible when a saved copy is missing, cloud-only, unplayable, larger than source, over cap, silent, or missing metadata (`Sources/ShrinkrollCore/PostSaveVerifier.swift`). |
| **Delicate Media Skip Policy** | Skip Slow-Mo, Cinematic, Spatial video, Live Photos, Bursts, and Hidden assets by default in v1 with visible reason badges (`MediaEligibility.swift`). | Re-encoding these formats via standard single-track SDR/HDR pipelines strips variable frame-rate ramps, depth maps, stereo MV-HEVC views, or paired motion clips. |
| **Native Visual & Token Bridge** | Pure Apple semantic surfaces (`systemGroupedBackground`, `secondarySystemGroupedBackground`), `SF Pro` Dynamic Type, and `SF Symbols`, bridged with the Nil Nag Cross-Studio Design Charter's 4-way `(light, lightHigh, dark, darkHigh)` Fired Terracotta signature tint and semantic safety roles (planned in Phase 3 `DESIGN.md`). | Passes the iOS native HIG test (zero web clay textures or `.woff2` fonts inside the app) while guaranteeing WCAG AA (`>= 4.5:1`) in standard Light/Dark and enhanced contrast in Increase Contrast mode. |

## Approval & Confirmation Design

Shrinkroll calibrates confirmation friction strictly to user consequence, following `approval-confirmation` principles (WYSIWYG `< 30s` preview, stakes differentiation, explicit reversibility, non-binary modifications, batch safety, and fail-closed cancellation).

### Stakes Calibration Matrix

| Stakes Tier | Trigger Workflow | Pre-Action Preview (`< 30s`) | Modification Options | Cancel / Dismiss / Timeout Default |
| :--- | :--- | :--- | :--- | :--- |
| **1. Routine** | **`Share Copy`** (`Chat 10 MB` or `Email 25 MB` on an unedited standard clip — *Phase 3 deliverable*) | Preset byte cap, estimated output size, explicit **`"Location removed"`** (default) or **`"Location included"`** status indicator, and `"Original stays untouched in Photos"` note shown inline before tap and before opening the Share Sheet. | Switch `10 MB` / `25 MB`, toggle `HEVC` / `H.264`, or 1-tap toggle **`Location removed` / `Location included`** inline (defaulting external-share copies to `Location removed`). | **Fail closed:** Cancel stops `AVAssetWriter` and deletes temp file; Photos library untouched. |
| **2. Notable** | **Pre-Encode Warning Sheet** (`ActiveSheet.preEncodeConfirm`) whenever media transformations apply | Lists exact item title, original decimal size, selected preset/codec, and plain bullet disclosures for every active `MediaWarning`:<br>• **`2560 px` resize & HDR gain-map loss** (still photos)<br>• **HDR → SDR conversion** (`H.264` on HDR video)<br>• **Multi-track / Spatial Audio → Stereo AAC downmix** (`>= 2` audio tracks)<br>• **Non-destructive edit bake-in** (flattens Photos edits)<br>• **RAW + JPEG pair** (warns RAW original is separate) | Switch back to `HEVC` (to preserve video HDR), toggle GPS handling, skip the item, or cancel. In batch selection, items needing confirmation or trimming are **excluded from blind batch start** with an explicit skipped-count summary so high-stakes warnings are never rubber-stamped. | **Fail closed:** Sheet dismissal, app backgrounding, or source revision drift (`sourceRevisionFingerprint` change) cancels encoding until re-confirmed. |
| **3. Significant** | **Post-Save Verification Sheet** (`ActiveSheet.verification`) & **Batch Photo Triage Delete Prompt** | Side-by-side playable/zoomable `Original` vs. `Saved Copy` preview, exact decimal sizes (`842.0 MB → 118.4 MB`, bytes saved), verified property checkmarks, non-carried metadata disclosure, **`"Pending (~X GB) — frees up after emptying Recently Deleted"`**, 30-day recovery window, and verbatim iCloud notice: *"If iCloud Photos is turned on, moving items to Recently Deleted removes them across all synced Apple devices."* | Play/scrub both copies, choose **`Keep Both`** (`PostSaveDefaultAction`), or unqueue individual items in Triage/Similar before committing `PHAssetChangeRequest.deleteAssets(_:)`. | **Fail closed:** Dismissing the sheet or force-quitting keeps **both** copies in Photos and preserves the pending decision for later review; zero silent timeouts ever delete an original. |
| **4. Critical** | **Trimmed Video Post-Save Decision** (`receipt.wasTrimmed == true` after `.cannotFit` trim) | Highlights trimmed time span (e.g., `0:00–5:43 of 8:00` for `Chat 10 MB`), defaults the primary emphasized button to **`Keep Both (Recommended)`**, and gates **`Move Original to Recently Deleted`** behind a **second explicit confirmation dialog** (*baseline prototype gap: `CompressionSheetsView.swift` currently renders only an inline warning banner before calling `acceptVerifiedDelete`; dialog + unit test added in Phase 3 Step 2*) displaying verbatim: *"This copy is trimmed—moving the original to Recently Deleted will permanently lose the trimmed-out footage once Recently Deleted is emptied."* | Keep both copies (1-tap safe default) or re-trim and encode another segment from the preserved original. | **Fail closed:** Defaults to **`Keep Both`**; cancelling or dismissing never moves the untrimmed original. |

## Failure & Recovery Choreography

Every multi-step compression and library mutation is persisted atomically after each state transition (`QueuePersistenceStore` + `PlaceholderJournalStore` in `Sources/ShrinkrollApp/Services/SafetyGuards.swift`), following `failure-choreography` principles so partial progress never vanishes and errors never endanger original media.

### Preserved, Lost & Uncertain State Matrix

| Interruption / Failure Case | Preserved State (Reusable) | Lost State (Recreation Cost) | Uncertain State & Automated Verification | User Recovery Options |
| :--- | :--- | :--- | :--- | :--- |
| **1. App killed between Photos save and delete decision** | Newly saved `PHAsset` in Apple Photos, original `PHAsset`, `CompressionJobSpec`, and attempt-matched `PlaceholderJournalStore` entry (`interruptedBetweenSaveAndDelete` / `interruptedDuringSave`). | Zero encoding work lost (`0s` re-encode cost). | Saved copy integrity if killed mid-verify → `recoverOnLaunch` + `PostSaveVerifier` re-fetches `savedAssetID` locally before presenting options. | Calm **`Interrupted Save Ready to Verify`** banner → **`Review & Recover`** → inspect verified copy → choose **`Move Original to Recently Deleted`** or **`Keep Both`** without re-encoding. (If queue JSON is damaged, `unpairedJournalEntries` surfaces preserved saved-copy records and advises checking Photos before retrying.) |
| **2. App backgrounded mid-encode (`Save & Free Space`)** | Original `PHAsset` untouched; earlier completed items in batch retain their `VerifiedSaveReceipt`; queue order and settings persisted as `.interruptedForRestart`. | Incomplete temporary file for the single in-flight item (purged immediately inside short `beginBackgroundTask`; must restart that item from `0%`). | None — incomplete `AVAssetWriter` containers are deleted immediately rather than risked. | Does **not** silently auto-restart on foreground return (protecting battery and device thermals); surfaces the calm **`Interrupted Compression`** banner offering explicit user-controlled **`Resume`** or **`Cancel`** (remove item from queue). *(Baseline prototype gap: the banner in `ShrinkrollApp.swift` currently offers only `Resume`; adding `Cancel` / remove is scheduled in Phase 3 Step 2.)* |
| **3. `saveFailed(reason)`** | Original `PHAsset` untouched; earlier completed batch items preserved. | Current item's temporary encode attempt. | None — `lastResolvedAttemptID` cleared cleanly. | **`Retry`** item (*baseline prototype gap: currently `Dismiss` only clears the error banner; adding `Retry` is scheduled in Phase 3 Step 2*), inspect free storage / Photos permissions, or **`Dismiss`** and remove from queue. |
| **4. `verificationFailed(savedAssetID, reasons)`** | Original `PHAsset` 100% untouched and protected (`BatchQueueStateMachine` blocks all delete transitions). | Defective new copy in Photos (`savedAssetID`) fails quality/metadata gate. | Defective copy sits in Photos until user decides → `ActiveSheet.defectiveCopy` lists exact `VerificationFailureReason` values. | **`Delete Defective Copy`** (deletes **only** `savedAssetID` via `PHAssetChangeRequest.deleteAssets`), **`Delete & Retry`**, or **`Keep Both`** (never prompts to delete `originalAssetID`). |
| **5. `.cannotFit` (pre-encode) or `.exceededCap` (post-encode VBR spike) in `Save & Free Space`** | Original `PHAsset` untouched; user preset context preserved. | On `.cannotFit`: `0s` wasted (caught pre-encode). On `.exceededCap`: encode + 1 automatic `0.85×` retry discarded (`temp` file deleted). | None — Shrinkroll never mislabels an oversized file as `<= 10 MB` or `<= 25 MB`. | Inline **Trim Range** sheet clamped to `<= maxDurationSeconds` (`343s = 5:43` for `Chat 10 MB` or `859s = 14:19` for `Email 25 MB` with audio at the `150 kbps` video + `64 kbps` audio floor), **1-tap `Switch to Email 25 MB`** (from `Chat 10 MB`; *baseline prototype gap: `TrimRequiredSheet` currently offers only `Balanced 1080p` — adding `Switch to Email 25 MB` is scheduled in Phase 3 Step 2*), **1-tap `Switch to Balanced 1080p`** (for library space saving only), or **`Cancel`**. |
| **6. Insufficient Free Disk Space (`FreeSpaceGuard`)** | Original library and queue untouched (`0` bytes written). | None (`0s` wasted; blocked before `AVAssetWriter` starts). | Available capacity queried from `volumeAvailableCapacityForImportantUsage` against `max(2.5 × estimatedOutputBytes, 250_000_000 bytes)`. | Plain explanation showing required vs. available decimal `MB` → user empties `Recently Deleted` in Apple Photos or compresses a smaller item first, then taps **`Try Again`**. |
| **7. Limited Photo Library (`PHAuthorizationStatus.limited`)** | Selected items scan, compress, and triage normally with zero crashes. | Unselected library items are invisible to Shrinkroll by user choice. | None. | Calm inline **`Limited Photos Access`** bar with `44×44pt` **`Select More Photos…`** button calling `presentLimitedLibraryPicker` (never modal nagging). |
| **8. App backgrounded mid-`Share Copy` encode** *(Phase 3)* | Original `PHAsset` untouched; zero Photos writes or library queue records created; chosen `Share Copy` preset and GPS toggle preserved. | Incomplete temporary file for the in-flight `Share Copy` export (cancels `AVAssetWriter` and purges partial temp file immediately inside short `beginBackgroundTask`). | None — partial temp containers are never shared or retained. | Foreground return surfaces a clean **`Retry`** or **`Cancel`** banner/action without touching Apple Photos or auto-restarting silently. |
| **9. Cancelled Share Sheet or failed share target (`Share Copy`)** *(Phase 3)* | Verified temporary export file (playable, `<= targetCapBytes`, and GPS state verified as `"Location removed"` or `"Location included"`) stays available for the current session (`0s` re-encode cost); Photos untouched. | None unless user chooses **Done**. | Share Sheet dismissed with `completed == false` or target extension failure. | Inline **`"Ready to share"`** surface keeps the verified temp copy ready with **`Share Again`** or **`Done (Discard Temp Copy)`** so accidental dismissal never forces re-encoding; temp file is purged cleanly on **`Done`**, completed share dismissal, starting a new job, or app termination / next-launch sweep. |
| **10. `.cannotFit` or `.exceededCap` inside `Share Copy`** *(Phase 3)* | Original `PHAsset` untouched; `Share Copy` non-destructive context preserved. | On `.cannotFit`: `0s` wasted. On `.exceededCap`: temp encode + 1 automatic `0.85×` retry purged. | None — never opens Share Sheet with an over-cap file. | Restricts recovery options strictly to **`Trim to Fit`** (`<= maxDurationSeconds`: `5:43` for `Chat 10 MB`, `14:19` for `Email 25 MB` with audio), **`Switch to Email 25 MB`** (from `Chat 10 MB`), or **`Cancel`** — **explicitly forbidding `Switch to Balanced 1080p`** inside `Share Copy` so `Share Copy` never mutates Photos. |

### Calibrated Failure Explanation Depth (L1 / L2 / L3)

- **Level 1 (User-facing headline — always visible):** Plain task outcome with zero blame (e.g., *"Saved copy did not pass verification — your original video is untouched."* or *"Not enough free storage to start encoding."*).
- **Level 2 (Actionable detail — always visible):** Exact reason and next step in decimal units (e.g., *"Shrinkroll needs at least 420.0 MB free (295.0 MB available) because it saves and verifies the compressed copy before moving the original. Empty Recently Deleted in Photos, then try again."* or *"This 8:00 clip exceeds Chat 10 MB — trim to 5:43 or shorter to fit above the minimum quality floor."*).
- **Level 3 (Technical detail — expandable disclosure when applicable; *baseline prototype gap: no expandable technical failure disclosure exists yet; scheduled in Phase 3 Step 2*):** Exact failed `VerificationFailureReason` enum cases (e.g., `exceededTargetCap(10,412,800 B > 10,000,000 B)`, `audioDropped`, `durationDrift(0.8s > 0.5s)`) so users filing an open-source GitHub issue or emailing support can copy exact facts without exposing private filenames or photo contents.

## Trust Calibration & UX Microcopy

### Calibrated Confidence & Evidence Rules (`trust-calibration`)

1. **Explicit Decimal `MB` Everywhere:** Every preset chip, video row, free-space alert, and verification receipt uses SI base-10 units (`1 MB = 1,000,000 bytes`, `1 GB = 1,000,000,000 bytes`) via `DecimalByteFormatter`, with a clear helper note on upload presets (*"Uses decimal MB: 10 MB = 10,000,000 bytes"*).
2. **`Pending` vs. `Confirmed` Storage Ledger (`Sources/ShrinkrollCore/SavingsLedger.swift`):**
   - Moving an original to `Recently Deleted` increments **`Pending`** bytes only—labeled verbatim: **`"Pending (~X GB) — frees up after emptying Recently Deleted"`**.
   - Bytes move from **`Pending`** to **`Confirmed`** **only** when the user explicitly taps **`I Emptied Recently Deleted`** in `Settings & Trust` and confirms the dialog. Choosing **`Keep Both`** records `0` reclaimed bytes (`keptBoth: true`).
3. **Cloud-Only Media Transparency:**
   - Items where `PHImageResultIsInCloudKey` indicates cloud storage display **`In iCloud — size unknown`** and sort after known-size local items.
   - Zero automatic downloads occur during library scanning. Tapping an iCloud item fetches it via Apple's `Photos` framework; if `NWPathMonitor` reports cellular connectivity, Shrinkroll pauses first with an explicit **`Download Over Cellular Data?`** confirmation.
4. **Honest Verified Checklist & Non-Carried Metadata Disclosure:**
   - The Post-Save Verification Sheet separates **Confirmed on Saved Copy** from **Not Carried Over by System**:
     - *Confirmed:* Local file playable/decodable, exact before/after decimal bytes (`outputBytes < originalBytes` and `<= targetCapBytes`), duration within `±0.5s` of full or trimmed range, video track count, `>= 1` playable audio track (noting stereo mixdown if source had multiple tracks), `creationDate` (`±1.0s`), `location` preserved (`±0.0005°`) or verified stripped when `Preserve GPS` is OFF, `isFavorite`, user-created `PHAssetCollection` album memberships, and `caption` when `#available(iOS 27, *)`.
     - *Disclosed as Not Carried Over:* Apple Photos captions/descriptions on **iOS 17–26** (no public PhotoKit caption write API prior to iOS 27), **Shared Album** links/comments, and **non-destructive edit history stacks** (edits are baked into the compressed output).
5. **Non-Destructive `Skipped in v1` Badges:**
   - Every skipped media format displays a calm badge and 1-line reason instead of failing or flattening silently:
     - `Skipped in v1 — Slow-Motion` (*"Kept untouched to preserve variable frame-rate timing."*)
     - `Skipped in v1 — Cinematic` (*"Kept untouched to preserve adjustable depth-of-field data."*)
     - `Skipped in v1 — Spatial Video` (*"Kept untouched to preserve stereoscopic 3D MV-HEVC tracks."*)
     - `Skipped in v1 — Live Photo` (*"Kept untouched to preserve the paired motion clip."*)
     - `Skipped in v1 — Burst Stack` (*"Kept untouched to preserve all burst frames."*)
     - `Skipped in v1 — Hidden` (*"Hidden items are never scanned or modified."*)

### Standardized 6-Item Nil Nag "Settings & Trust" Anatomy

Per Section 3 of the Nil Nag Cross-Studio Design Charter, `SettingsTrustTabView.swift` must present all six standardized studio trust items in calm plain language:

1. **Data storage & sync status:** Plain statement that all scanning, `Vision` clustering, and video/photo encoding run **100% on this device**, with zero Nil Nag servers, zero accounts, and zero background cloud sync (optional iCloud Photo downloads use only Apple's Photos framework when tapped).
2. **Privacy summary (`Data Not Collected`):** Plain-language summary matching `PrivacyInfo.xcprivacy` (`NSPrivacyTracking = false`, zero analytics/ad/crash SDKs) and naming the three local Required-Reason API uses (`CA92.1` local preferences/savings ledger, `C617.1` local temp export file timestamps, `E174.1` free-disk-space pre-check) plus a link to `https://nilnag.github.io/shrinkroll/privacy.html`.
3. **Open source & support:** Direct links to the public `GNU AGPL-3.0` repository (`https://github.com/nilnag/shrinkroll`), GitHub Issues (`https://github.com/nilnag/shrinkroll/issues`), direct non-GitHub support email (`mailto:nilnag@stevenhay.com` and `https://nilnag.github.io/shrinkroll/support.html`), and **Private Vulnerability Reporting** (`https://github.com/nilnag/shrinkroll/security`).
4. **Data export & portability:** Clear statement that Shrinkroll never traps media in a proprietary database or vault—every saved copy is written directly to Apple Photos (or shared directly via the system Share Sheet) in standard `HEVC` / `H.264` MP4/MOV and `HEIC` / `JPEG` formats that work with every standard reader, AirDrop, and Files workflow with zero account or paywall gate.
5. **Quiet rating row:** A single `"Rate on the App Store"` link, paired in code (`Sources/ShrinkrollCore/ReviewPromptPolicy.swift`) with at most **one** non-repeating production `AppStore.requestReview(in:)` call (verified via read-only `AppTransaction.shared` `.production` check so TestFlight and `DEBUG` never consume it) triggered only after a verified compression saving `>= 100 MB` (`100,000,000` bytes) and never after an error, `.cannotFit`, or cancellation.
6. **Quiet studio shelf:** A restrained `"More Apps by Nil Nag"` section linking quietly to sibling apps (such as `Glovebook`) and `https://nilnag.github.io/` with zero modal popups, badges, or upsell banners (*baseline prototype gap: the `Glovebook` row in `SettingsTrustTabView.swift` is currently plain text with no link; added in Phase 3 Step 3*).

### UX Microcopy Rules (`ux-writing`)

- **Plain language (ISO 24495-1:2023):** Target 7th–8th grade reading level, active voice, `8–14` words per helper/status sentence, and `2–4` word verb-first button labels (`Share 10 MB Copy`, `Save & Verify`, `Move Original to Recently Deleted`, `Keep Both`, `Select More Photos…`, `Delete Defective Copy`).
- **Ban vague or blameful copy:** Never use `"OK"`, `"Submit"`, `"Invalid input"`, `"Error occurred"`, or `"Reclaimed X GB!"` before `Recently Deleted` is emptied.
- **Multi-modal cues:** Pair every status pill and banner with an `SF Symbol`, clear text label, and 4-way high-contrast semantic role—never color alone.
- **App Store metadata separation:** Keep `$0.99` and all blocked third-party/platform trademarks out of `docs/APP-STORE.md` listing fields and screenshot captions (`Tests/test_hygiene.py`).

## Steps & Handoff to Phase 3

Phase 3 (`DESIGN.md` & SwiftUI Visual/UX Alignment) will execute these ordered deliverables from [`PRODUCT.md`](../../PRODUCT.md) and this requirements plan:

1. **Author `DESIGN.md` (planned in Phase 3):** Bridge the Nil Nag Cross-Studio Design Charter's 4-way `(light, lightHigh, dark, darkHigh)` Fired Terracotta app signature tint and semantic safety tokens (**Verified/Safe** Onyina Jade, **Caution/Pending** Kiln Gold, **Destructive** Ember Crimson) onto pure native iOS/iPadOS semantic surfaces (`ShrinkrollPalette`), preserving `SF Pro` Dynamic Type, `SF Symbols`, and `.monospacedDigit()` byte counters.
2. **Implement the Two Explicit Video Intents UI, `Share Copy` Flow & Critical Trim-Delete Second Confirmation:**
   - Update `Sources/ShrinkrollApp/Views/VideosTabView.swift`, `Sources/ShrinkrollApp/Views/CompressionSheetsView.swift`, and `Sources/ShrinkrollApp/State/AppViewModel+Execution.swift` so users choose explicitly between **`Share Copy`** (`Chat 10 MB`, `Email 25 MB` → default GPS strip `Location removed` with visible 1-tap `Location included` toggle → temp encode → verify playability, audio, decimal byte cap, and temp-file GPS metadata state → display `"Location removed"` / `"Location included"` and open native Share Sheet → retain inline `"Ready to share"` card with `Share Again` / `Done (Discard Temp Copy)` on cancelled/failed share or purge temp file on completed share / `Done` / termination, while suppressing `Switch to Balanced 1080p` on `.cannotFit` and offering `Retry` / `Cancel` on background interruption) and **`Save & Free Space`** (`Balanced 1080p`, `Max Save 720p`, `Chat 10 MB`, `Email 25 MB` → save to Photos → `PostSaveVerifier` → verified post-save review).
   - Close the baseline Critical-tier confirmation gap in `Sources/ShrinkrollApp/Views/CompressionSheetsView.swift` (`PostSaveVerificationSheet`, which currently renders only an inline warning banner before calling `acceptVerifiedDelete`): add an explicit **second confirmation dialog** displaying `PostSaveVerifier.trimmedWarningMessage` before `acceptVerifiedDelete` executes whenever `receipt.wasTrimmed == true`, paired with a dedicated unit test verifying trimmed-delete confirmation gating.
   - Close the remaining recovery-control and diagnostic gaps: add **`Cancel` / remove** alongside `Resume` on `.interruptedForRestart` items (`ShrinkrollApp.swift`), add **`Retry`** on `saveFailed` banners, add **`Switch to Email 25 MB`** inside Save & Free Space `TrimRequiredSheet`, and add an expandable **Level 3 technical failure detail** disclosure on failure/verification sheets.
   - Implement the 1-tap **`Keep This One`** similar-photo keeper override across `Sources/ShrinkrollApp/Services/MediaModels.swift` (making `keeperID` mutable or replacing the group value cleanly), `Sources/ShrinkrollApp/Views/PhotosTabView.swift`, and `Sources/ShrinkrollApp/State/AppViewModel.swift`, backed by unit tests confirming a keeper swap updates `duplicateIDs`, queued triage decisions, and `bulkDuplicateKeeperByID`.
3. **Complete the 6-Item Settings & Trust Contract:** Verify `Sources/ShrinkrollApp/Views/SettingsTrustTabView.swift` includes explicit links for GitHub Issues (`https://github.com/nilnag/shrinkroll/issues`) and Private Vulnerability Reporting (`https://github.com/nilnag/shrinkroll/security`), the explicit standard-format Apple Photos portability row, and a real tappable link on the `"More Apps by Nil Nag"` `Glovebook` row alongside data storage, `Data Not Collected` summary, and the single quiet rating row.
4. **Refine iPadOS 17+ Adaptive Layout & Accessibility Parity:** Audit regular-width multi-column layouts, side-by-side verification previews, `AX5` Dynamic Type wrapping, Increase Contrast token contrast (`>= 4.5:1`), Reduce Motion transitions, VoiceOver labels across `Keep` / `Queue` / `Undo` triage buttons, and `Localizable.xcstrings` entries.
5. **Update `docs/APP-STORE.md` for `Share Copy`, `Resume` Wording & Real-Device QA:** Expand `docs/APP-STORE.md` (which currently lists 10 physical real-device QA checks and does not yet cover `Share Copy`) by adding the 11th real-device hardware check for `Share Copy` (temp-file lifecycle, default GPS strip vs. `Location included` verification, `"Ready to share"` cancel/retry surface, and zero Photos library mutation), updating the App Store description and App Review notes to cover `Share Copy` alongside `Save & Free Space`, and fixing the stale `"restarts on return"` wording to match explicit user-controlled `Resume` / `Cancel` while keeping `Tests/test_hygiene.py` price- and trademark-clean.
6. **Re-verify Hygiene, Unit/Media Tests & Simulator Captures:** Regenerate `Shrinkroll.xcodeproj` if files are added (`python3 generate_project.py`), pass `bash test.sh`, and verify Light, Dark, Increase Contrast, and `AX5` simulator passes on iPhone and 13-inch iPad before physical real-device QA.

## Verification

1. **Planning Gate:**
   - `agent-kit plan-gate check docs/plans/2026-12-30-shrinkroll-ux-requirements.md --repo .` (run from repository root) exits `0` with zero blocking placeholders and zero broken submodule paths.
2. **`impeccable` Product Context Gate:**
   - Running `impeccable context` from the repository root (`.`) resolves `PRODUCT.md` cleanly with `platform: "ios"` and **no** `PLATFORM_INFERRED` warning.
3. **Automated Offline Test & Hygiene Gate (`bash test.sh`):**
   - `ShrinkrollCoreTests` and `ShrinkrollMediaTests` pass 100% offline (`BitrateCalculator`, `PostSaveVerifier`, `BatchQueueStateMachine`, `FreeSpaceGuard`, `MediaEligibility`, `SimilarityClusterer`, `SwipeTriageModel`, `SavingsLedger`, `ReviewPromptPolicy`, `PhotoCompressionEngine`, `ImageIntegrityVerifier`, `SafetyGuards`).
   - `Tests/test_hygiene.py`, `Tests/test_project_generator.py`, and `Tests/test_release_assets.py` pass with zero forbidden PhotoKit KVC/StoreKit tokens, verified `PrivacyInfo.xcprivacy` reasons (`CA92.1`, `C617.1`, `E174.1`), verified `docs/APP-STORE.md` metadata limits, and opaque sRGB PNG checks.
4. **Pre-Submission Physical Real-Device QA Gate (`docs/APP-STORE.md`):**
   - Note: `docs/APP-STORE.md` currently contains 10 physical real-device checks and does not yet cover `Share Copy`. After Phase 3 Step 5 adds the 11th `Share Copy` check, complete all 11 hardware checks in `docs/APP-STORE.md` (iCloud Wi-Fi/cellular download gating, 4K HDR HEVC preservation + H.264 warning, Spatial Audio stereo mixdown, Limited Library picker, Airplane Mode, VoiceOver `44×44pt` parity, Dynamic Type XXL, Reduce Motion, `interruptedBetweenSaveAndDelete` force-quit recovery + explicit foreground `Resume` / `Cancel`, the new `Share Copy` temp-file & GPS-strip lifecycle check, and real-device opaque sRGB screenshots).

## Risks & Re-plan

| Risk | Likelihood / Impact | Mitigation & Re-plan Trigger |
| :--- | :--- | :--- |
| **Share Sheet temp file deleted while target app is still reading, or lost on accidental sheet dismissal** | Medium / High (broken share payload or wasted re-encode) | Purge the `Share Copy` temporary file inside `UIActivityViewController.completionWithItemsHandler` only when `completed == true`; when `completed == false` (cancelled or failed target), retain the verified temp file on the inline `"Ready to share"` surface (`Share Again` / `Done (Discard Temp Copy)`) and purge on `Done`, new job start, app termination, or next-launch stale-file sweep—never `onDisappear` before activity completion. Re-plan to copy-on-demand `NSItemProvider` file representation if any third-party share extension holds asynchronous file handles past completion. |
| **High-motion 4K VBR clips overshoot `10 MB` / `25 MB` even after `0.85×` retry** | Low / Medium (encode rejected by `.exceededCap`) | `92%` safety headroom + 1 automatic `0.85×` retry handles normal VBR variance; if still over cap, fail closed with `.exceededCap` and offer shorter trim or `Email 25 MB`. Re-plan encoder profile (`maxLongEdgePixels` step-down from `1280` to `960` on retry) if physical hardware testing shows `> 5%` retry failures on 60fps clips. |
| **Apple Photos captions cannot be written via public API on iOS 17–26** | Confirmed platform limit / Medium | Disclose non-preservation of Photos captions on iOS 17–26 clearly in the verification sheet (and before encoding when `source.caption` is non-empty), while enabling public `PHAssetChangeRequest.caption` write + verification automatically under `#available(iOS 27, *)`. |
| **Large libraries (`> 20,000` photos) slow down `Vision` similarity scanning** | Medium / Medium | Scope `Vision` feature-print extraction to selected month buckets or incremental cancellable batches off the main thread (`PhotoCompressionEngine` actor) with responsive progress and instant cancel. Re-plan batch window size if physical device thermal profiling exceeds `.nominal`/`.fair` on 1,000-photo months. |
