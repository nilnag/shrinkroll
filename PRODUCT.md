# Product

<!-- impeccable:product-schema 1 -->

## Platform

ios

## Users

- **Primary — Upload-blocked and storage-full iPhone and iPad owners:** Everyday people who either need to shrink a large 4K video right now to fit a strict `10 MB` chat or `25 MB` email attachment cap without altering their original, or need to reclaim gigabytes of local device storage from huge videos, oversized 48 MP / RAW+JPEG photos, near-duplicate shots, and months of old screenshots without risking lost memories or `$7.99/week` cleaner subscriptions.
- **Secondary — Privacy-conscious and open-source skeptics:** Users with large offline or iCloud-optimized libraries (including Airplane Mode travelers and Limited Photo Library users) who refuse cloud-uploading compressors and ad-supported utilities, and verify `GNU AGPL-3.0` source code, `Data Not Collected` privacy manifests, and metadata handling before deleting originals.

## Product Purpose

Help iPhone and iPad owners shrink large videos and oversized still photos, send size-capped video copies immediately (**Share Copy**: **Approved for v1, not yet built (Phase 3)**), and clear old screenshots and near-duplicate photos 100% locally on their device—never uploading media to external servers, never silently flattening delicate camera formats, and never offering to move an original to Apple Photos' 30-day `Recently Deleted` album until the saved replacement has been re-fetched and verified locally.

## Positioning

A `$0.99` paid-upfront, zero-subscription, `GNU AGPL-3.0` open-source iOS and iPadOS compressor and camera-roll cleaner that runs entirely on-device (`Data Not Collected`), separates non-destructive **Share Copy** exports (`10 MB` / `25 MB` decimal caps straight to the system Share Sheet — **Approved for v1, not yet built (Phase 3)**) from **Save & Free Space** library replacements, and enforces an unforgeable post-save verification gate (playability, decimal byte size, duration, audio track presence, creation date, GPS choice, favorites, and user albums) before touching any original.

## Operating Context

- Native Swift 6 and SwiftUI **Operate** application for **iOS 17+ and iPadOS 17+** (`Sources/ShrinkrollCore/` and `Sources/ShrinkrollApp/`), paired with a zero-JavaScript static Project Pages site (`site/`).
- Used in short, high-stakes moments: right after hitting an upload rejection in chat or mail, right after seeing an `"iPhone Storage Almost Full"` system warning with under `500 MB` free, or during focused periodic cleanup of monthly screenshots and travel duplicates on iPhone or iPad.
- Interacts directly with the user's live Apple Photos library (`PhotoKit`, `AVFoundation`, `VideoToolbox`, `ImageIO`, `Vision`), where iCloud Photos `"Optimize Storage"`, Limited Library permissions, cellular data constraints, device thermals, Low Power Mode, and multi-device iCloud deletion sync are everyday realities.
- Full UX workflows, approval gates, failure recovery rules, and Phase 3 handoff specifications live in [docs/plans/2026-12-30-shrinkroll-ux-requirements.md](docs/plans/2026-12-30-shrinkroll-ux-requirements.md).

## Capabilities and Constraints

- **Two explicit video intents:**
  - **Share Copy (`Approved for v1, not yet built (Phase 3)`)** (`Chat 10 MB = 10,000,000 bytes`, `Email 25 MB = 25,000,000 bytes`): Encodes to a temporary local file, defaults external-share copies to strip GPS location (**`Location removed`**) with a visible 1-tap toggle if the user explicitly wants **`Location included`**, always displays `"Location removed"` or `"Location included"` clearly before opening the Share Sheet, verifies playability, audio, decimal byte-cap compliance, and that the temporary file's GPS metadata state matches the user's choice, opens the native Share Sheet leaving the original untouched in Photos, retains an inline `"Ready to share"` surface (`Share Again` / `Done (Discard Temp Copy)`) if the Share Sheet is cancelled or a share target fails, and purges the temporary file cleanly on completed share, `Done`, or app termination.
  - **Save & Free Space** (`Balanced 1080p`, `Max Save 720p`, `Chat 10 MB`, `Email 25 MB`): Saves to Apple Photos, re-fetches the saved `PHAsset` locally (`isNetworkAccessAllowed = false`), verifies all integrity and metadata rules, and then offers **Move Original to Recently Deleted** vs. **Keep Both**—defaulting to **Keep Both** whenever a clip was trimmed (currently renders an inline warning banner in `CompressionSheetsView.swift`; the **Critical-tier second explicit confirmation dialog** on trimmed-video original deletion is **`Approved for v1, not yet built (Phase 3)`**).
- **Full v1 photo cleanup suite:** `2560 px` max longest-edge large-photo compression (with upfront HDR gain-map disclosure), on-device `Vision` feature-print similarity clustering (deterministic sharpest/largest keeper pre-selected with group-wipeout prevention; 1-tap **`Keep This One`** keeper override is **`Approved for v1, not yet built (Phase 3)`**), and month-by-month screenshot/photo triage with full button parity alongside swipe gestures.
- **Strict decimal byte math & cap safety:** `1 MB` always means `1,000,000` decimal bytes (`92%` safety headroom, `150 kbps` minimum video bitrate floor, `.cannotFit` inline trim or preset-switch prompt, and at most one `0.85×` VBR overshoot retry before failing closed with `.exceededCap`).
- **Non-destructive special-media skip rules:** Slow-Motion, Cinematic, Spatial video, Live Photos, Burst stacks, and Hidden items are skipped by default in v1 with clear explanatory badges rather than silently flattened.
- **Public APIs, strict concurrency & zero external dependencies:** `SWIFT_VERSION = 6.0` with complete concurrency checking, zero third-party packages, zero private PhotoKit KVC calls (`value(forKey:)` is banned), zero StoreKit purchase/IAP code (read-only `AppTransaction.shared` + at most one production `AppStore.requestReview(in:)` call after `>= 100 MB` verified savings), and free-disk-space pre-checks (`max(2.5 × estimatedOutputBytes, 250,000,000 bytes)`). See [AGENTS.md](AGENTS.md) and [PrivacyInfo.xcprivacy](PrivacyInfo.xcprivacy).
- **Licensing & App Store boundaries:** Source code is licensed under `GNU AGPL-3.0` ([LICENSE](LICENSE)), while `site/`, app icons, repo art, and screenshots carry `CC BY-NC-ND 4.0` with reserved Nil Nag trademarks. App Store metadata ([docs/APP-STORE.md](docs/APP-STORE.md)) never includes currency prices (Guideline 2.3.7) or third-party trademarks.
- **Deferred post-v1:** Native macOS / Mac Catalyst distribution and re-encoding pipelines for Live Photos, Slow-Motion, Cinematic, or Spatial media remain out of scope for v1.

## Brand Commitments

- **Endorsed studio identity:** **Shrinkroll** is built by **Nil Nag** (`nilnag`) under the Nil Nag Cross-Studio Design Charter. It upholds the studio's shared ethics floor (`P-01`–`P-12`), plain-language voice (ISO 24495-1:2023), fail-closed safety habits, and standardized 6-item **Settings & Trust** anatomy (on-device storage status, `Data Not Collected` summary matching [PrivacyInfo.xcprivacy](PrivacyInfo.xcprivacy), public `AGPL-3.0` repository / GitHub Issues / `nilnag@stevenhay.com` / Private Vulnerability Reporting, standard-format Apple Photos portability with zero lock-in, one quiet rating row, and a quiet `"More Apps by Nil Nag"` shelf; adding explicit `GitHub Issues`, `Private Vulnerability Reporting`, and standard-format portability rows in `SettingsTrustTabView.swift` is **`Approved for v1, not yet built (Phase 3)`**).
- **Studio taglines:** Uses Nil Nag's price-free commitment (`Honest apps. Private by default. Open source.`) in App Store contexts and pairs with the studio website commitment (`Honest apps. $0.99. Open source.`) on web surfaces where pricing is permitted.
- **Voice:** Calm, factual, plain language with zero hype, zero fake urgency, zero storage-panic scare tactics, and zero blame when an encode cannot fit or needs free disk space.

## Evidence on Hand

- **Verified repository artifacts:**
  - `Sources/ShrinkrollCore/` and `Sources/ShrinkrollApp/` — Working Swift 6 core engines, deterministic post-save verifier, atomic queue/placeholder crash-recovery journal, and SwiftUI views covered by offline unit, media, project-generator, and hygiene test suites (`test.sh`).
  - [PrivacyInfo.xcprivacy](PrivacyInfo.xcprivacy) — Verified `Data Not Collected` manifest declaring only `CA92.1`, `C617.1`, and `E174.1`.
  - [docs/APP-STORE.md](docs/APP-STORE.md) and `site/` — Byte-verified App Store submission metadata, review notes, hardware QA checklist, and zero-JavaScript static Project Pages (`https://nilnag.github.io/shrinkroll/`).
  - `docs/screenshots/` and `site/screenshots/` — Opaque sRGB simulator layout captures for iPhone (`1206×2622`), 13-inch iPad Pro (`2064×2752`), universal 16:9 header, and web gallery.
- **Absences not to fabricate:** Shrinkroll is in pre-launch / TestFlight QA. Zero App Store download counts, star ratings, user reviews, customer testimonials, press quotes, live App Store store-page links, measured physical real-device screenshots, or 20-second physical hardware demo clips exist yet. Simulator captures in `docs/screenshots/` are illustrative layout demos that must be replaced with measured physical hardware captures before App Store submission. In addition, planned Phase 3 v1 capabilities must never be described as already built in the current baseline prototype:
  - **`Share Copy` intent selector & Share Sheet flow** (including its default-stripped GPS `Location removed` / `Location included` 1-tap toggle, pre-share GPS verification, and `"Ready to share"` retry/discard card — **`Approved for v1, not yet built (Phase 3)`**).
  - **Critical-tier second confirmation dialog on trimmed-video original deletion** (`CompressionSheetsView.swift` currently renders only an inline warning banner and primary `Keep Both (Recommended)` button before calling `acceptVerifiedDelete` — **`Approved for v1, not yet built (Phase 3)`**).
  - **Remaining `Settings & Trust` rows** (`GitHub Issues` link, `Private Vulnerability Reporting` link, and explicit Apple Photos standard-format portability row in `SettingsTrustTabView.swift`, plus adding the `Share Copy` check and copy to `docs/APP-STORE.md` — **`Approved for v1, not yet built (Phase 3)`**).
  - **Similar-photo 1-tap keeper override (`Keep This One`)** (`PhotosTabView.swift` currently renders only `Queue N Duplicate(s)` with no button or tap action on group photos, and `SimilarPhotoGroup.keeperID` is currently a constant in `MediaModels.swift` — **`Approved for v1, not yet built (Phase 3)`**).

## Product Principles

1. **Separate temporary sharing from library replacement:** Make **Share Copy** (`10 MB` / `25 MB` straight to the Share Sheet with zero Photos library changes — **`Approved for v1, not yet built (Phase 3)`**) unmistakably distinct from **Save & Free Space** (verified replacement saved to Photos before optional original cleanup), governed by [docs/plans/2026-12-30-shrinkroll-ux-requirements.md](docs/plans/2026-12-30-shrinkroll-ux-requirements.md).
2. **Verify locally before ever offering deletion (fail closed):** Never offer to move an original to Apple Photos' 30-day `Recently Deleted` album until the saved `PHAsset` is re-fetched locally and passes playability, decimal size, duration, audio, and metadata checks; default trimmed clips to **Keep Both** and gate trimmed-original deletion behind a Critical-tier second explicit confirmation dialog (**`Approved for v1, not yet built (Phase 3)`**), and delete only the defective new copy (`Delete Defective Copy`) if verification fails.
3. **Preserve progress across crashes and interruptions:** Persist queue and save-attempt state atomically so a force-quit or crash between saving and deleting resumes directly into verification without re-encoding, and backgrounding mid-encode cancels and cleans temporary files safely for a clean restart.
4. **Calibrate trust with exact decimal math and honest limits:** Report sizes strictly in decimal `MB`/`GB` (`1 MB = 1,000,000 bytes`), keep **`Pending`** savings (`Recently Deleted` not yet emptied) separate from **`Confirmed`** savings, badge cloud-only items **`In iCloud — size unknown`** with zero silent cellular pulls, skip delicate v1 formats with plain reason badges, and disclose non-carried system metadata upfront.
5. **Respect ownership, privacy, and attention:** Charge `$0.99` once with zero ads, zero tracking, zero developer servers, zero subscriptions, public `GNU AGPL-3.0` code, standard-format media portability, and at most one quiet production review request after `>= 100 MB` of verified savings.

## Accessibility & Inclusion

- Conform to native iOS and iPadOS Human Interface Guidelines across compact iPhone screens and regular-width iPad layouts, keeping every interactive control inside safe areas with a minimum `44×44` point touch target.
- Guarantee complete gesture parity: Month-by-Month Triage provides explicit `44×44` point **Keep**, **Queue**, and **Undo** buttons bound to the same state model as horizontal swipe gestures so VoiceOver, Switch Control, and Voice Control users never rely on drag gestures.
- Support Dynamic Type across all standard and accessibility sizes (`AX1` through `AX5`) without clipped text, maintain WCAG AA (`>= 4.5:1`) contrast across Light, Dark, and Increase Contrast modes, honor Reduce Motion, use aligned numeric digits for byte counts and progress figures, and keep all user-facing strings localizable in `Localizable.xcstrings`.
