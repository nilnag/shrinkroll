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
