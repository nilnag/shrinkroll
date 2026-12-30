# Shrinkroll — App Store Submission Guide

## App Store Listing Metadata (Character- & Byte-Verified)

- **Title (≤30 chars):** `Shrinkroll: Video Compressor` (28 chars)
- **Subtitle (≤30 chars):** `Open Source. Local Only.` (24 chars)
- **Promotional Text (≤170 chars):** `Shrink large 4K videos and clear old screenshots right on your device. Open-source, offline by default, and checks every saved copy before moving originals.` (156 chars)
- **Bundle ID Default:** `local.nilnag.shrinkroll.app`
- **Primary Category:** Photo & Video · **Secondary Category:** Utilities
- **Privacy Label:** `Data Not Collected`
- **License:** `GNU AGPL-3.0` (app source on GitHub); official App Store releases are distributed under Apple's Standard EULA.

> Guideline 2.3.7 rule: Never place `$0.99` or any currency price inside the App Store Title, Subtitle, Promotional Text, Keywords, Description, or Screenshots. Keep third-party app and brand trademarks out of all App Store metadata.

### Multi-Locale Keywords (≤100 UTF-8 Bytes, Every Token >2 Chars, Zero Trademarks)

The US App Store indexes both `en-US` and `es-MX`. Never repeat words already present in the Title or Subtitle.

| Locale | Keywords (≤100 UTF-8 bytes) | UTF-8 Bytes | Strategy |
| :--- | :--- | :--- | :--- |
| `en-US` | `photo cleaner,free up space,reduce file size,duplicate,offline,storage,burst,screenshot,hevc,shrink` | 99 bytes | Core compression, camera roll cleanup, and offline intent |
| `es-MX` *(indexes in US)* | `compress video,mp4,mov,uhd,email,chat,resize,camera roll,swipe,privacy,batch,cleaner,raw,megabyte` | 97 bytes | Additional US English long-tail upload caps and media terms |
| `en-GB` / `en-CA` / `en-AU` | `video shrinker,photo compressor,clean storage,duplicate photos,batch compress,offline,private,heic` | 98 bytes | Commonwealth phrasing and HEIC/batch focus |

## Pricing & Zero-Nag Review Flow

- **Pricing:** Paid upfront **`$0.99`** (zero In-App Purchases badge, zero subscriptions, zero trial traps, zero StoreKit purchase/IAP code).
- **Read-only StoreKit usage:** Shrinkroll imports `StoreKit` solely to read `AppTransaction.shared` (verifying a production App Store install so TestFlight and debug builds never consume the one-shot review prompt) and call Apple's current `AppStore.requestReview(in:)` API at most **once** per production install after a verified compression saving **≥100 MB** (never after an error, `.cannotFit`, or delete cancellation).
- **Settings link:** A single quiet `"Rate on the App Store"` row sits in **Settings & Trust** with zero repeat nagging.

## Live URLs Required Before Submission

- **Marketing URL:** `https://nilnag.github.io/shrinkroll/`
- **Privacy Policy URL:** `https://nilnag.github.io/shrinkroll/privacy.html`
- **Support URL:** `https://nilnag.github.io/shrinkroll/support.html`
- **Press Kit URL:** `https://nilnag.github.io/shrinkroll/press.html`
- **Direct Contact Email:** `nilnag@stevenhay.com`
- **Public Source Code:** `https://github.com/nilnag/shrinkroll`
- **Private Vulnerability Reporting:** `https://github.com/nilnag/shrinkroll/security`

## App Store Description

Shrink large 4K videos and oversized photos right on your device. No accounts, no ads, no tracking, and no cloud uploads.

Shrinkroll is built for people who want a calm, honest tool to shrink big video files and clean up old screenshots without handing their photo library to remote servers or weekly subscriptions.

### Two Clear Video Workflows: Share Copy & Save Space
- **Share Copy (`Chat 10 MB` or `Email 25 MB`):** Export a verified temporary file straight to the system Share Sheet while leaving your original video untouched in Photos. External-share copies default to stripping GPS coordinates (`Location removed`) with a single-tap `Location included` toggle, verify playability, audio, size cap, and GPS state before sharing, and retain an inline `"Ready to share"` card if you cancel the Share Sheet so you never re-encode twice.
- **Save & Free Space (`Balanced 1080p`, `Max Save 720p`, `Chat 10 MB`, `Email 25 MB`):** Save a compressed replacement to your Photos library and see your largest local videos sorted biggest-first in clear decimal MB and GB (`1 MB = 1,000,000 bytes`).
- Keep HDR color with HEVC by default, or switch to H.264 when you need broader compatibility (with a clear notice before HDR-to-SDR conversion).
- If a long clip cannot fit inside a strict size cap, Shrinkroll tells you upfront and lets you trim the clip or switch to `Email 25 MB`. Trimmed library saves default to keeping both copies and require an explicit second confirmation before moving the full-length original to Recently Deleted.

### Clear Old Screenshots & Similar Shots Safely
- Review old screenshots month by month using swipe gestures or single-tap Keep, Queue, and Undo buttons built for screen reader support and one-handed use.
- Group near-duplicate photos using on-device image matching, pre-selecting the sharpest high-resolution shot and providing a single-tap `Keep This One` override on every sibling photo.
- Keep GPS location on personal library copies by default while stripping location automatically on temporary `Share Copy` exports unless you choose to include it.

### Verifies Every Saved Copy Before Touching Originals
- Shrinkroll saves the compressed file to your Photos library, re-fetches the saved item, and checks playability, file size, duration, audio tracks, and metadata before offering to move the original.
- Originals move only to the 30-day Recently Deleted album—never permanently erased.
- Preserves creation date, GPS location (when enabled), favorites, and user-created album membership, and discloses honestly what the system cannot carry over.
- Skips delicate formats automatically (Slow-Motion, Cinematic, Spatial video, motion-paired photos, Burst stacks, and Hidden items) with clear badges so nothing gets flattened silently.
- Warns clearly before encoding edited media, paired RAW+JPEG originals, or multi-track audio clips.

### Private & Open Source by Design
- 100% on-device processing with zero developer servers and zero third-party SDKs.
- Cloud-stored items stay clearly badged and never download silently—you tap first, with an extra confirmation before using cellular data.
- Full application source code is published in a public open-source repository under GNU AGPL-3.0 so anyone can inspect how their library is handled.

## 5-Frame Screenshot Storyboard & Asset Matrix

All App Store and website screenshots must be exported as **opaque sRGB PNGs (`hasAlpha: no`, no `tRNS` chunk)** with **zero currency prices** and **zero competitor or third-party brand names**.

> **Pre-submission requirement:** Illustrative simulator demo captures exist solely for layout validation and site scaffolding and **must be replaced with measured physical real-device captures** before submitting to App Store Connect.

### 5-Frame Storyboard

| Frame | Slug | Headline | Visual Focus |
| :--- | :--- | :--- | :--- |
| **1** | `01-hero` | `"Shrink 4K Videos Locally"` | Before/After hero showing `Chat 10 MB` & `Email 25 MB` presets and `"0 bytes uploaded"` |
| **2** | `02-largest` | `"Find Space Hogs Fast"` | Videos tab ranked biggest-first in decimal MB/GB with explicit `"In iCloud"` badge |
| **3** | `03-trust` | `"Open Source. Zero Tracking."` | Settings & Trust tab highlighting `AGPL-3.0`, `Data Not Collected`, no ads, no accounts |
| **4** | `04-triage` | `"Clear Old Screenshots Safely"` | Month-by-month screenshot swipe triage with explicit Keep/Queue buttons & `"Recently Deleted (30 days)"` recovery |
| **5** | `05-verified` | `"Checks Copy Before Delete"` | Post-save verification checkmarks (playability, size, duration, audio, metadata, albums) before moving originals |

### Asset Matrix

| Asset Set | Exact Filenames | Resolution (px) | Format |
| :--- | :--- | :--- | :--- |
| **iPhone (6.3" / Medium)** | `docs/screenshots/iphone-medium-01-hero.png`, `iphone-medium-02-largest.png`, `iphone-medium-03-trust.png`, `iphone-medium-04-triage.png`, `iphone-medium-05-verified.png` | `1206×2622` | Opaque sRGB PNG (`hasAlpha: no`) |
| **iPad Pro 13"** | `docs/screenshots/ipad-13-01-hero.png`, `ipad-13-02-largest.png`, `ipad-13-03-trust.png`, `ipad-13-04-triage.png`, `ipad-13-05-verified.png` | `2064×2752` | Opaque sRGB PNG (`hasAlpha: no`) |
| **Universal Header (16:9)** | `docs/screenshots/universal-header-16x9.png` | `5244×2950` | Opaque sRGB PNG (`hasAlpha: no`) |
| **Website Gallery (1x/2x web)** | `site/screenshots/01-hero.png`, `02-largest.png`, `03-trust.png`, `04-triage.png`, `05-verified.png` | `603×1311` | Opaque sRGB PNG (`hasAlpha: no`) |

## App Review Notes

- **Sign-In NOT Required:** Shrinkroll has zero accounts, zero sign-in flows, zero ads, zero analytics, and zero developer servers. Every feature works immediately offline.
- **Public PhotoKit APIs Only:** Uses only public `Photos` / `AVFoundation` / `Vision` APIs (zero private KVC keys such as `value(forKey:)`). Local vs. cloud-stored media is detected via `isNetworkAccessAllowed = false` and `PHImageResultIsInCloudKey`.
- **Privacy Manifest (`PrivacyInfo.xcprivacy`):** Matches **`Data Not Collected`** (`NSPrivacyTracking = false`, empty `NSPrivacyTrackingDomains` and `NSPrivacyCollectedDataTypes`) and declares only the three Required-Reason API categories used locally:
  - `NSPrivacyAccessedAPICategoryUserDefaults` — **`CA92.1`** (local preferences and savings ledger)
  - `NSPrivacyAccessedAPICategoryFileTimestamp` — **`C617.1`** (timestamps on local temporary export files)
  - `NSPrivacyAccessedAPICategoryDiskSpace` — **`E174.1`** (checking free storage before encoding)
- **Optional Photos Cloud Downloads:** Cloud-only assets are clearly badged and never downloaded automatically. Download runs solely through Apple's Photos framework after an explicit user tap, plus an additional cellular confirmation prompt when off Wi-Fi.
- **Two Non-Destructive Video Workflows (`Share Copy` vs. `Save & Free Space`):** `Share Copy` encodes a temporary `Chat 10 MB` or `Email 25 MB` file inside the app sandbox, strips GPS coordinates by default (`Location removed`, verified before opening `UIActivityViewController`), leaves the Photos library untouched, and cleans up temporary files on completion, `Done`, or termination. `Save & Free Space` saves the compressed asset to Photos, re-fetches it by `localIdentifier` (`isNetworkAccessAllowed = false`), verifies playability, size reduction, duration, audio presence, and preserved metadata, and only then offers `PHAssetChangeRequest.deleteAssets(_:)` (moving originals to Apple Photos' 30-day **Recently Deleted** album, with a second explicit confirmation dialog when `wasTrimmed == true`).
- **StoreKit Usage:** Paid upfront (`$0.99`) with zero in-app purchases or subscriptions. `StoreKit` is used exclusively for read-only `AppTransaction.shared` environment checking and one-time production `AppStore.requestReview(in:)` after `≥100 MB` of verified savings.

## Physical Real-Device QA Checklist (Required Before Public Submission)

- [ ] **iCloud Download (Wi-Fi & Cellular):** Verify cloud-only assets display `"In iCloud"` without silent downloads; confirm explicit user tap downloads on Wi-Fi and prompts for cellular confirmation when off Wi-Fi.
- [ ] **HDR HEVC Preservation:** Encode a real 4K 60fps HDR / Dolby Vision clip with HEVC; verify HDR transfer is preserved and that switching to H.264 triggers the HDR-to-SDR warning before encoding.
- [ ] **Multi-Track / Spatial Audio:** Test a multi-track audio video (e.g., stereo AAC + Spatial Audio); verify the pre-encode mixdown warning appears and the saved copy passes verification with a playable stereo audio track.
- [ ] **Limited Library Picker:** Grant Limited Photo Library access and confirm the inline **`Select More Photos…`** bar opens `presentLimitedLibraryPicker` cleanly with zero crashes or nagging.
- [ ] **Airplane Mode:** Enable Airplane Mode and confirm scanning, video/photo compression, screenshot triage, and post-save verification succeed 100% offline.
- [ ] **VoiceOver:** Navigate Videos, Photos (including swipe triage Keep/Queue buttons), and Settings & Trust using VoiceOver; confirm every control has clear labels and minimum `44×44pt` targets.
- [ ] **Dynamic Type:** Test up to Accessibility XXL font sizes across all tabs, sheets, and verification cards with no clipped text or broken layouts.
- [ ] **Reduce Motion:** Enable Reduce Motion and confirm all transitions and triage cards respect the setting cleanly.
- [ ] **Interrupted-Save Recovery:** Force-quit the app immediately after saving a compressed copy and before confirming deletion; relaunch and verify recovery resumes cleanly in `interruptedBetweenSaveAndDelete` (offering **Move Original to Recently Deleted** or **Keep Both**) without re-encoding, and verify backgrounding mid-encode cancels the partial temporary file cleanly and pauses for explicit user-controlled **Resume** or **Cancel** on return.
- [ ] **Share Copy Temp Lifecycle & GPS Strip:** Encode a 4K GPS-tagged clip in **Share Copy** (`Chat 10 MB` and `Email 25 MB`); verify `"Location removed"` is default and strips GPS from the temporary shared file while leaving the Photos original and savings ledger untouched, verify toggling `"Location included"` preserves GPS on the temp file, confirm cancelling the Share Sheet retains the inline `"Ready to share"` card (**Share Again** / **Done**), and confirm completing share or tapping **Done** purges the temporary file.
- [ ] **Real-Device Screenshots & 20-Sec Silent Demo Clip:** Capture final opaque sRGB PNGs (`1206×2622`, `2064×2752`, `5244×2950`, `603×1311`, `hasAlpha: no`) on physical hardware replacing illustrative simulator demo captures, and record the measured 20-second silent demo clip for the Press Kit and launch posts.
