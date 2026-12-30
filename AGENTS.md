# Shrinkroll — Agent Operating Rules

Native Apple (Swift 6 / SwiftUI for iOS 17+ and iPadOS 17+) on-device photo & video compressor and storage cleaner by **Nil Nag** (`nilnag/shrinkroll`).

## Non-Negotiable Architecture & Ethics

- **Zero dependencies, zero telemetry, zero ads, zero StoreKit:** Paid Upfront `$0.99`. Never add analytics, crash SDKs, ad SDKs, subscriptions, or developer servers. Keep `PrivacyInfo.xcprivacy` aligned with App Store **`Data Not Collected`** and Required-Reason APIs (`CA92.1`, `C617.1`, `E174.1`).
- **Swift 6 strict concurrency:** Keep `SWIFT_VERSION = 6.0` and complete concurrency checking enabled. Use `@MainActor @Observable` for UI, pure `Sendable` value types in `ShrinkrollCore` (zero `@unchecked Sendable`), dedicated `PhotoLibraryActor` for PhotoKit callbacks, and `VideoCompressionEngine` actor for `AVAssetReader`/`AVAssetWriter`.
- **Public PhotoKit APIs only:** Strictly ban KVC (`value(forKey:)`) access to undocumented keys (`locallyAvailable`, `fileSize`, etc.). Use `isNetworkAccessAllowed = false` + `PHImageResultIsInCloudKey` and `PHAssetMediaSubtype.spatialMedia`.
- **Never lose originals:** Save output to Photos, re-fetch by `localIdentifier`, verify playability, size, duration against `expectedDuration` (full or trimmed range), `>= 1` playable audio track when source has audio, and metadata (`caption` on iOS 27+) *before* offering `PHAssetChangeRequest.deleteAssets(_:)`. Default trimmed encodes to **Keep Both**.
- **Decimal MB caps:** Define `1 MB = 1_000_000 bytes`, 92% headroom, `150_000` bps video floor, `.cannotFit` trim prompt, and post-encode size verification.
- **License carve-outs:** `LICENSE` is verbatim `AGPL-3.0`. `site/LICENSE`, `Assets.xcassets/AppIcon.appiconset/LICENSE`, and `docs/screenshots/LICENSE` are verbatim `CC BY-NC-ND 4.0` with separate trademark reservation.

## Build, Signing & Test Hygiene

- **External build root:** Store intermediates, DerivedData, and caches under `~/Library/Developer/Projects/Shrinkroll/` (never inside this repo).
- **Generated Xcode project:** Never hand-edit `Shrinkroll.xcodeproj`; regenerate via `python3 generate_project.py`.
- **Fail-closed signing:** Verify archives with `python3 Tests/check_signing.py` (`codesign --verify --strict`). Pin `PATH="/usr/bin:/bin:/usr/sbin:/sbin"` for `xcodebuild -exportArchive`.
- **TDD offline gate:** Run `bash test.sh` before every commit.

## Studio Product & UX Decision Rules

Phase 3 (`R1`) and post-v1 (`R2`–`R3`) work in this repository follows the six Nil Nag Cross-Studio Design Charter rules, anchored in `PRODUCT.md`, `docs/plans/2026-12-30-shrinkroll-ux-requirements.md`, and `docs/plans/2026-12-30-shrinkroll-roadmap.md`:

1. **Auditable Local Dependency Standard:** Network, ad, telemetry, attribution, cloud, and opaque closed-binary SDKs are permanently banned. Minimal checksum/SHA-pinned `GNU AGPL-3.0`-compatible local libraries and custom `CoreML` `.mlmodelc` models (with auditable training/conversion notes) are permitted under the studio charter only when they measurably improve UX; today `Package.swift` and `Tests/test_hygiene.py` enforce zero external SwiftPM dependencies.
2. **Privacy-Stratified Local AI:** Static-weight, zero-training, zero-telemetry local inference only: deterministic Swift (`Sources/ShrinkrollCore/`) first → built-in iOS 17+ `Vision` / `VisionKit` / `NaturalLanguage` + custom `CoreML` `.mlmodelc` (100% local AI inside app sandbox, works with Apple Intelligence OFF) → optional, visibly disclosed `#available(iOS 26, *)` enhancements (never required for core jobs; never used for exact decimal byte math or safety gates).
3. **Permission Minimalism Ladder:** Tier 0 zero-blanket system extensions/pickers (`ShareLink`, planned `R2` Photos Share Extension / `AppIntents` with zero full-library permission) → Tier 1 just-in-time scoped permissions on tap → Tier 2 full `PhotoKit` access only for whole-library sorting and similarity clustering (always paired with `PHAuthorizationStatus.limited` support, plain explanation, and `GNU AGPL-3.0` source auditability) → Tier 3 permanent refusal (`Always` GPS, Contacts, ATT).
4. **Principled Intent Queries Over Custom Cloud SDKs:** Separate temporary external sharing (`Share Copy`, GPS stripped by default) from library replacement (`Save & Free Space`) via native OS Share Sheet and `PhotoKit` boundaries—never third-party cloud SDKs.
5. **Ecosystem Openness (`P-08`):** Write standard `HEVC`/`H.264` and `HEIC`/`JPEG` outputs directly to Apple Photos or the system Share Sheet with zero proprietary vault lock-in, and recommend ethical peers rather than cloning them.
6. **Value × Dependency × Risk Release Ordering:** Execute `R1`–`R3` in `docs/plans/2026-12-30-shrinkroll-roadmap.md` strictly by persona value, technical dependencies, and verification risk—never by technology category.
7. **Take C 4-Way SwiftUI Token Bridge & 6-Item `Settings & Trust` Anatomy:** Keep pure native iOS/iPadOS semantic surfaces, `SF Pro` Dynamic Type, and `SF Symbols` (zero web clay textures or `.woff2` fonts) bridged with 4-way `(light, lightHigh, dark, darkHigh)` semantic tokens—**Fired Terracotta** signature tint `(#8C3B08, #6B2800, #F09A4F, #FFB878)`, **Onyina Jade** Verified/Safe `(#0D5E43, #064A33, #53CFA0, #70F0BE)`, **Kiln Gold** Caution/Pending `(#754300, #593100, #F0BC54, #FFD275)`, and **Ember Crimson** Destructive `(#9C1E19, #7A100C, #FF857D, #FFA6A1)`—and keep all 6 standardized trust items complete in `Sources/ShrinkrollApp/Views/SettingsTrustTabView.swift` (on-device storage status, `Data Not Collected` summary matching `PrivacyInfo.xcprivacy`, `GNU AGPL-3.0` repo / GitHub Issues / `nilnag@stevenhay.com` / Private Vulnerability Reporting, standard-format Apple Photos portability, one quiet rating row, and a quiet `"More Apps by Nil Nag"` shelf).
