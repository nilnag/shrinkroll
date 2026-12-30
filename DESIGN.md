---
name: Shrinkroll
description: Native iOS & iPadOS 17+ video and photo compressor bridging Nil Nag's Take C Dual-Firing Clay tokens onto pure Apple HIG semantic surfaces.
colors:
  terracotta-light: "#8C3B08"
  terracotta-hc-light: "#6B2800"
  terracotta-dark: "#F09A4F"
  terracotta-hc-dark: "#FFB878"
  jade-light: "#0D5E43"
  jade-hc-light: "#064A33"
  jade-dark: "#53CFA0"
  jade-hc-dark: "#70F0BE"
  kiln-gold-light: "#754300"
  kiln-gold-hc-light: "#593100"
  kiln-gold-dark: "#F0BC54"
  kiln-gold-hc-dark: "#FFD275"
  ember-crimson-light: "#9C1E19"
  ember-crimson-hc-light: "#7A100C"
  ember-crimson-dark: "#FF857D"
  ember-crimson-hc-dark: "#FFA6A1"
  muted-umber-light: "#544840"
  muted-umber-hc-light: "#3A302A"
  muted-ash-dark: "#B5AAA0"
  muted-ash-hc-dark: "#D8CFC7"
  pure-white-label: "#FFFFFF"
  ios-grouped-light: "#F2F2F7"
  ios-card-light: "#FFFFFF"
  ios-grouped-dark: "#000000"
  ios-card-dark: "#1C1C1E"
  web-buff-ground: "#F3EAE0"
  web-buff-slab: "#E8DDD0"
  web-buff-well: "#DDD0C0"
  web-clay-border: "#CBBBA8"
  web-charred-ink: "#1B1512"
  web-blackware-ground: "#171412"
  web-blackware-slab: "#221D19"
typography:
  large-title:
    fontFamily: "SF Pro Display, -apple-system, BlinkMacSystemFont, sans-serif"
    fontSize: "2.125rem"
    fontWeight: 700
    lineHeight: 1.15
    letterSpacing: "-0.02em"
  title:
    fontFamily: "SF Pro Display, -apple-system, BlinkMacSystemFont, sans-serif"
    fontSize: "1.25rem"
    fontWeight: 600
    lineHeight: 1.25
    letterSpacing: "-0.015em"
  headline:
    fontFamily: "SF Pro Text, -apple-system, BlinkMacSystemFont, sans-serif"
    fontSize: "1.0625rem"
    fontWeight: 600
    lineHeight: 1.3
  body:
    fontFamily: "SF Pro Text, -apple-system, BlinkMacSystemFont, sans-serif"
    fontSize: "1.0625rem"
    fontWeight: 400
    lineHeight: 1.45
  subheadline:
    fontFamily: "SF Pro Text, -apple-system, BlinkMacSystemFont, sans-serif"
    fontSize: "0.9375rem"
    fontWeight: 500
    lineHeight: 1.38
    fontFeature: "tnum"
  footnote:
    fontFamily: "SF Pro Text, -apple-system, BlinkMacSystemFont, sans-serif"
    fontSize: "0.8125rem"
    fontWeight: 400
    lineHeight: 1.38
    fontFeature: "tnum"
  caption-badge:
    fontFamily: "SF Pro Text, -apple-system, BlinkMacSystemFont, sans-serif"
    fontSize: "0.75rem"
    fontWeight: 600
    lineHeight: 1.25
    fontFeature: "tnum"
  diagnostic-mono:
    fontFamily: "SF Mono, ui-monospace, Menlo, Consolas, monospace"
    fontSize: "0.75rem"
    fontWeight: 400
    lineHeight: 1.4
rounded:
  thumbnail: "10px"
  banner: "12px"
  card: "14px"
  triage: "16px"
  pill: "999px"
spacing:
  xs: "6px"
  sm: "10px"
  md: "14px"
  lg: "16px"
  xl: "24px"
components:
  button-terracotta:
    backgroundColor: "{colors.terracotta-light}"
    textColor: "{colors.pure-white-label}"
    typography: "{typography.subheadline}"
    rounded: "{rounded.banner}"
    padding: "10px 16px"
    height: "44px"
  button-terracotta-hc:
    backgroundColor: "{colors.terracotta-hc-light}"
    textColor: "{colors.pure-white-label}"
  button-jade:
    backgroundColor: "{colors.jade-light}"
    textColor: "{colors.pure-white-label}"
    typography: "{typography.subheadline}"
    rounded: "{rounded.banner}"
    padding: "10px 16px"
    height: "44px"
  button-danger:
    backgroundColor: "{colors.ember-crimson-light}"
    textColor: "{colors.pure-white-label}"
    typography: "{typography.subheadline}"
    rounded: "{rounded.banner}"
    padding: "10px 16px"
    height: "44px"
  media-card:
    backgroundColor: "{colors.ios-card-light}"
    textColor: "{colors.web-charred-ink}"
    rounded: "{rounded.card}"
    padding: "14px"
  status-pill-jade:
    textColor: "{colors.jade-light}"
    typography: "{typography.caption-badge}"
    rounded: "{rounded.pill}"
    padding: "3px 8px"
---

# Design System: Shrinkroll

## Overview

**Creative North Star: "Dual-Firing Clay — Native Precision & Kiln-Verified Proof"**

Shrinkroll belongs to Nil Nag's endorsed studio world (*Anansi's Shattered Pot — Dual-Firing Clay*) while respecting the strict operating grammar of iOS 17+ and iPadOS 17+. When an iPhone or iPad user hits a strict `10 MB` chat upload wall or an `"iPhone Storage Almost Full"` warning, they do not want decorative web textures inside a camera-roll utility. They want unmistakable native Apple controls, calm plain-language disclosures, and unforgeable proof that their original memories are safe before anything moves to `Recently Deleted`.

Inside the native app (`Operate` mode), web clay grain, CSS bevel shadows, and `.woff2` fonts stay completely out. Shrinkroll anchors itself on pure Apple semantic surfaces (`systemGroupedBackground`, `secondarySystemGroupedBackground`), system `Material` bars, `SF Pro` Dynamic Type up to `AX5`, and baseline-aligned `SF Symbols`. Nil Nag's Take C earthenware identity enters through the exact layer Apple leaves open to brand character: a 4-way `(light, lightHigh, dark, darkHigh)` token bridge led by **Fired Terracotta** as the app's single interactive signature tint, **Onyina Jade** for verified receipts and privacy-safe `Location removed` proofs, **Kiln Gold** for pending and caution notices, and **Ember Crimson** for destructive or failed states.

Across Shrinkroll's companion zero-JavaScript static Project Pages (`site/`), icons (`Assets.xcassets/AppIcon.appiconset/`), and repository banners (`docs/art/`), the full Dual-Firing Clay material system takes center stage: two embossed Fired Terracotta compression slabs step inward along a `135°` kiln diagonal around a verified Onyina Jade corner notch on Warm Sun-Baked Buff Slip (`#F3EAE0` / `#EFE5D8`) in Light Mode and Smoke-Fired Blackware (`#171412`) in Dark Mode, enforcing zero CSS `url(` calls and zero third-party network requests.

**Key Characteristics:**
- Native iOS/iPadOS HIG architecture (`TabView`, `NavigationStack`, `.insetGrouped` lists, system sheets, and `UIActivityViewController`) with zero web-ported card chrome or custom navigation gestures.
- Four-way `(light, lightHigh, dark, darkHigh)` `ShrinkrollPalette` semantic bridge achieving WCAG AA (`>= 4.63:1` across tinted pills and `>= 5.91:1` on plain surfaces) in standard appearances and WCAG AAA (`>= 7.45:1` for body, heading, and badge text on plain semantic surfaces, `>= 10.32:1` on filled CTA buttons; custom translucent pill/banner washes clear to `0%` fill with `1.5pt` borders) under Increase Contrast.
- Unmistakable visual and structural separation between non-destructive **Share Copy** (`Chat 10 MB` / `Email 25 MB`, `Location removed` by default, zero Photos library mutation) and **Save & Free Space** (verified `PHAsset` replacement before optional 30-day `Recently Deleted` cleanup).
- Adaptive iPadOS 17+ regular-width two-column media grids and side-by-side comparison panes that collapse cleanly to vertical stacks in compact width and Accessibility Dynamic Type sizes (`AX1`–`AX5`).
- Stepped Terracotta Compression Slabs app icon and zero-JavaScript static Project Pages (`site/styles.css`) unified under Nil Nag's Dual-Firing Clay tokens with zero CSS `url(` calls.

## Colors

Shrinkroll pairs pure iOS semantic system backgrounds with four kiln-fired 4-way mineral pigments and a warm high-contrast muted caption token so interactive actions, verified proofs, pending warnings, and destructive prompts remain distinguishable by hue, luminance, icon, and text label simultaneously.

### Primary
- **Fired Terracotta (`ShrinkrollPalette.terracottaAccent` & `terracottaButton`)** (`#8C3B08` Light, `#6B2800` Increase Contrast Light, `#F09A4F` Dark, `#FFB878` Increase Contrast Dark; filled CTA background `#8C3B08` normal / `#6B2800` Increase Contrast with `#FFFFFF` label ink): Root interactive `.tint(...)`, active preset chips, primary compression and `Share Copy` CTA buttons, active month capsules, and link accents.

### Secondary
- **Onyina Jade (`ShrinkrollPalette.jadeAccent` & `jadeButton`)** (`#0D5E43` Light, `#064A33` Increase Contrast Light, `#53CFA0` Dark, `#70F0BE` Increase Contrast Dark; filled safe button `#0D5E43` normal / `#064A33` Increase Contrast with `#FFFFFF` label ink): Reserved strictly for positive verification proofs—`VerifiedSaveReceipt` checkmarks, `"Location removed"` privacy badges, `"Ready to share"` headers, `Confirmed` storage savings, Similar-photo `Keeper` badges, and primary `Keep Both (Recommended)` safe actions.

### Tertiary
- **Kiln Gold (`ShrinkrollPalette.cautionAccent` & `cautionButton`)** (`#754300` Light, `#593100` Increase Contrast Light, `#F0BC54` Dark, `#FFD275` Increase Contrast Dark; filled caution button `#754300` normal / `#593100` Increase Contrast with `#FFFFFF` label ink): Non-blocking warnings, `Pending` storage savings waiting on `Recently Deleted`, `"Location included"` external-share notices, thermal/Low Power pacing banners, `.cannotFit` trim guidance, and `Skipped in v1` format badges.
- **Ember Crimson (`ShrinkrollPalette.dangerAccent` & `dangerButton`)** (`#9C1E19` Light, `#7A100C` Increase Contrast Light, `#FF857D` Dark, `#FFA6A1` Increase Contrast Dark; filled danger button `#9C1E19` normal / `#7A100C` Increase Contrast with `#FFFFFF` label ink): Destructive original-removal confirmation buttons, `Delete Defective Copy`, `Action Needed` error banners, and failed verification findings.

### Neutral
- **Native Apple Semantic Surfaces (`systemGroupedBackground` & `ShrinkrollPalette.surface`)** (`#F2F2F7` / `#FFFFFF` Light; `#000000` / `#1C1C1E` Dark): Pure UIKit-backed dynamic grouped backgrounds and elevated sheet cards that adapt automatically to Dark Mode, Split View elevation, and Increase Contrast.
- **Supporting Muted Caption (`ShrinkrollPalette.mutedText`)** (`#544840` Light, `#3A302A` Increase Contrast Light, `#B5AAA0` Dark, `#D8CFC7` Increase Contrast Dark): High-legibility secondary metadata, grouped section headers and footers, decimal byte subtitles, and disclosure descriptions achieving `>= 7.47:1` on primary system cards (`>= 6.12:1` on elevated dark modal cards).
- **Project Pages Dual-Firing Clay Neutrals (`site/styles.css`)** (`#F3EAE0` Warm Buff Slip ground, `#E8DDD0` raised slab, `#DDD0C0` debossed well, `#CBBBA8` clay border, and `#1B1512` charred-earth ink in Light; `#171412` Smoke-Fired Blackware ground and `#221D19` raised slab in Dark): Static web surfaces honoring Nil Nag's blanket ban on CSS `url(` calls inside app Project Pages.

### Named Rules

**The Four-Way Native Contrast Rule.** Every `ShrinkrollPalette` accent token must resolve dynamically across all four UIKit trait combinations (`light`, `lightHigh`, `dark`, `darkHigh`), achieving `>= 4.5:1` WCAG AA contrast in standard Light and Dark appearances (including `9%`–`14%` translucent tinted containers) and `>= 7.0:1` WCAG AAA contrast for body, heading, and badge text on plain semantic surfaces under Increase Contrast—where custom pills, banners, and chips clear translucent washes (`0%` fill + `1.5pt` border), and filled button backgrounds (`terracottaButton`, `jadeButton`, `cautionButton`, `dangerButton`) pair dark mineral fills with explicit `#FFFFFF` label ink (`>= 7.65:1` standard, `>= 10.32:1` Increase Contrast).

**The Earned Onyina Jade Rule.** Onyina Jade (`jadeAccent` / `jadeButton`) is never used as decorative chrome or generic primary navigation tint; it appears only when Shrinkroll has deterministically verified an outcome (`PostSaveVerifier`, `"Location removed"`, `"Ready to share"`, `Confirmed` savings, or protected `Keeper` selection).

## Typography

**Native App Fonts:** Apple system `SF Pro Display` and `SF Pro Text` via SwiftUI semantic Dynamic Type styles (`.largeTitle` through `.caption2`), scaling fluidly from `xSmall` through `AX5` without hardcoded point sizes.
**Numeric Alignment:** `.monospacedDigit()` (`tnum`) is applied to every decimal byte figure (`1.48 GB`, `10.0 MB`), duration (`2:22`), pixel dimension (`3840×2160`), percentage (`86%`), and queue counter so numbers never jitter during encoding or scanning.
**Diagnostic & Web Fonts:** `SF Mono` (`font(.caption.monospaced())`) is reserved strictly for expandable Level 3 `Technical Details` diagnostic codes; static Project Pages (`site/styles.css`) use a zero-network sans-serif stack (`Epilogue` / `SF Pro Display` headings, `Work Sans` / `SF Pro Text` body with `tabular-nums` tables).

### Hierarchy
- **Large Title (`.navigationTitle`)** (700 weight, Dynamic Type Large Title collapsing to inline on scroll): Top-level tab identity (`Shrinkroll`, `Photos`, `Settings & Trust`).
- **Sheet Title (`.title3.weight(.semibold)`)** (600 weight): Focused modal task headers (`Coastal Trail 4K HDR`, `Verify Copy`, `Trim to Fit Cap`).
- **Section Headline (`.headline`)** (600 weight): Primary list divisions (`Videos (Largest First)`, `Similar Photo Groups`, `Large Photos (Largest First)`).
- **Control & Metric Subheadline (`.subheadline.weight(.semibold)`)** (500–600 weight, `.monospacedDigit()` on metrics): Button labels, row titles, trim windows, and encoding percentages.
- **Helper Footnote (`.footnote`)** (400 weight, `ShrinkrollPalette.mutedText`): Plain-language explanations of decimal megabyte caps, 30-day `Recently Deleted` recovery, and metadata disclosures.
- **Badge & Diagnostic Caption (`.caption.weight(.semibold)` / `.caption.monospaced()`)** (400–600 weight): Multi-modal `StatusBadgePill` tags and sanitized Level 3 failure codes.

### Named Rules

**The Decimal Tabular Byte Rule.** Every file size, upload cap, trim timestamp, and storage ledger total must format in base-10 SI decimal units (`1 MB = 1,000,000 bytes`) via `DecimalByteFormatter` with `.monospacedDigit()` enabled, never binary `MiB` or proportional digits.

## Layout

- **Three-Tab Native Architecture:** Root `TabView` (`Videos` `film.stack`, `Photos` `photo.on.rectangle.angled`, `Settings` `gearshape`) keeps primary sections reachable in one thumb tap on iPhone and adapts cleanly on iPadOS 17+.
- **Adaptive iPadOS 17+ Regular-Width Grids:** When `horizontalSizeClass == .regular` and Dynamic Type is below Accessibility sizes, `VideosTabView` and `PhotosTabView` center content inside a `980pt` readable container (`860pt` on `SettingsTrustTabView`, `640pt` on single-card `Triage`) and arrange video, screenshot, and large-photo cards in 2-column adaptive `LazyVGrid` layouts (`minimum: 340pt–360pt`, `12pt–14pt` spacing).
- **Accessibility Dynamic Type Reflow (`AX1`–`AX5`):** Whenever `dynamicTypeSize.isAccessibilitySize` is active, grids, preset selectors, side-by-side comparison panes, `"Ready to share"` actions, and pinned bottom verification bars automatically reflow into single-column vertical stacks inside `ScrollView` so large labels never clip or crowd the viewport.
- **Touch Target Floor:** Every interactive button, segmented picker, toolbar control, month capsule, `Keep This One` sibling button, and `Settings & Trust` link enforces a minimum `44×44pt` hit area.

## Elevation & Depth

- **Native iOS Semantic Layering:** In-app cards sit flat on `Color(uiColor: .secondarySystemGroupedBackground)` over `.systemGroupedBackground` with a `1pt` adaptive `UIColor.separator` hairline (`0.20` alpha standard, `0.55` alpha Increase Contrast)—zero drop shadows or web textures inside SwiftUI views.
- **Translucent Tinted Status Containers:** `CalmBannerView` (`0.09` tint fill + `0.32` stroke) and `StatusBadgePill` (`0.14` tint fill + `0.38` stroke) group contextual alerts and format badges without heavy solid blocks, clearing to `0.0` fill + `1.5pt` `0.68`-alpha borders under Increase Contrast so badge text retains `>= 7.0:1` AAA contrast.
- **Web Three-Plane `135°` Clay Hierarchy (`site/styles.css`):** Companion Project Pages express Plane `0` Ground (`#F3EAE0` / `#171412`), Plane `+1` Raised Clay Slabs (`#E8DDD0` / `#221D19` with `inset 0 1px 0` top catchlight and soft downward contact crease), and Plane `−1` Debossed Kiln-Seal Callouts (`#DDD0C0` / `#110E0D` with inverted `inset 1px 1px 2px` top-left crease), flattening all shadows to `none` with `1.5px` borders under `@media (prefers-contrast: more)`.

### Named Rules

**The Native Surface Purity Rule.** Web clay shadows, debossed CSS wells, and raster grain belong exclusively to `site/` and brand artwork; native SwiftUI screens must use UIKit semantic grouped backgrounds, system `Material` bars, and `1pt` separator hairlines so Shrinkroll feels 100% native on iOS and iPadOS.

## Shapes

- **Continuous Squircle Radii (`.continuous`):** Media cards, active queue disclosures, and verification checklists use `14pt` continuous rounded corners; inline banners and buttons use `12pt`; thumbnails and comparison sub-panes use `10pt`; the swipeable `Triage` card uses `16pt`; status pills and month selectors use full `Capsule()` geometry.
- **Stepped Compression Slabs App Icon (`1024×1024`):** Two bevel-lit Fired Terracotta rounded slabs step inward along the `135°` diagonal toward a `45°` rotated Onyina Jade corner diamond notch (`rx="34"`), rendered as opaque sRGB PNGs across Light (`#EFE5D8`), Dark (`#171412`), and monochrome Tinted (`#121212`) appearances.
- **Full Perimeter Hairlines:** Every card, banner, and pill uses a complete four-sided stroke border—never one-sided accent bars.

## Components

### Intent & Preset Selector Card (`VideosTabView`)
Top control surface separating temporary sharing from library replacement.
- **Anatomy:** Segmented `Video Workflow` picker (**`Share Copy`** vs. **`Save & Free Space`**), plain-language workflow summary, adaptive `CompressionPreset` grid (`Chat 10 MB` & `Email 25 MB` in `Share Copy`; all four presets in `Save & Free Space`), and—when `Share Copy` is active—an inline GPS bar pairing a **`"Location removed"`** (Onyina Jade, default) or **`"Location included"`** (Kiln Gold) pill with a `44×44pt` 1-tap toggle button.

### Inline "Ready to share" Card (`VideosTabView`)
Non-punishing recovery card shown whenever a verified `Share Copy` is ready or after the system Share Sheet is dismissed without completing.
- **Anatomy:** `14pt` continuous card with a `1.5pt` Onyina Jade border, `Ready to share` header, verified location pill (`"Location removed"` / `"Location included"`), decimal byte receipt, `"Original untouched in Photos"` caption, and `44pt` **`Share Again`** (Fired Terracotta filled) + **`Done (Discard Temp Copy)`** buttons anchored to `UIActivityViewController`.

### Calm Status & Recovery Banner (`CalmBannerView`)
Reusable multi-modal alert for Limited Photos access, thermal pacing, interrupted queues, background-paused `Share Copy` exports, and recoverable errors.
- **Anatomy:** Leading `SF Symbol`, bold headline, `mutedText` explanation, optional expandable **`DisclosureGroup("Technical Details")`** with sanitized monospaced failure codes and `Copy Technical Details`, and up to two `44×44pt` action buttons (such as **`Resume`** + **`Cancel`**, or **`Retry`** + **`Dismiss`**).

### Post-Save Verification Sheet (`PostSaveVerificationSheet`)
Unforgeable fail-closed inspection gate presented before any original `PHAsset` can move to 30-day `Recently Deleted`.
- **Anatomy:** Side-by-side `Original` vs. `Saved Copy` summary panes on regular-width iPad (inline summary on compact width), iCloud cross-device deletion notice, verified property checklist (`checkmark.circle.fill` in Onyina Jade vs. `exclamationmark.triangle.fill` in Kiln Gold), expandable `Technical Details`, `Compare Original vs. Compressed` player sheet trigger, and stakes-calibrated decision buttons. When `receipt.wasTrimmed == true`, **`Keep Both (Recommended)`** is primary and **`Move Original to Recently Deleted`** is gated behind a Critical-tier second confirmation dialog displaying `PostSaveVerifier.trimmedWarningMessage`.

### Similar Photo Group Card (`PhotosTabView`)
Horizontal cluster review card powered by on-device `Vision` feature prints.
- **Anatomy:** Cluster header with `Keeper` pill and estimated reclaimable decimal bytes, horizontal scroll strip of `96×96pt` thumbnails where the active keeper wears a `2pt` Onyina Jade border and every non-keeper sibling provides a `44×44pt` **`Keep This One`** button (which atomically unqueues the newly chosen keeper and reparents remaining queued duplicates), above a `44pt` **`Queue N Duplicate(s)`** button.

### Standardized 6-Item Settings & Trust List (`SettingsTrustTabView`)
Native `.insetGrouped` list upholding Nil Nag's studio-wide transparency contract.
- **Anatomy:** Pending (Kiln Gold) vs. Confirmed (Onyina Jade) storage savings + `100% On-Device` status, `Compression Defaults` (`HEVC`/`H.264`, library `Preserve GPS`), `Data Export & Portability` (standard MP4/MOV & HEIC/JPEG formats with zero lock-in + metadata preservation rows), `Privacy Summary` (`Data Not Collected`, `CA92.1`, `C617.1`, `E174.1`), `Open Source & Support` (`AGPL-3.0` repo, `GitHub Issues`, `Private Vulnerability Reporting`, Support docs, `nilnag@stevenhay.com`), one quiet `Rate on the App Store` row, and `More Apps by Nil Nag` (`Glovebook` and `Nil Nag Studio` links).

## Do's and Don'ts

### Do:
- **Do** use `ShrinkrollPalette`'s 4-way `(light, lightHigh, dark, darkHigh)` tokens with explicit `#FFFFFF` labels on filled `*Button` styles—and clear custom translucent pill/banner washes under Increase Contrast—so body, heading, badge, and filled-button text on semantic surfaces exceeds `4.5:1` AA in standard modes and `7.0:1` AAA under Increase Contrast.
- **Do** keep `Share Copy` (`Chat 10 MB` / `Email 25 MB`, `Location removed` default, zero Photos writes) visually and behaviorally distinct from `Save & Free Space`, and suppress `Switch to Balanced 1080p` inside `Share Copy` `.cannotFit` sheets.
- **Do** pair every status color with an `SF Symbol` and explicit plain-language text (`"Location removed"`, `"Pending"`, `"Keeper"`, `"Skipped in v1"`), and format all byte counts in decimal `MB`/`GB` with `.monospacedDigit()`.
- **Do** provide `44×44pt` button alternatives (`Queue`, `Undo`, `Keep`, `Keep This One`) for every swipe or cluster workflow and reflow multi-column layouts vertically at `AX1`–`AX5`.
- **Do** scrub filesystem paths and private media filenames from expandable Level 3 `Technical Details` disclosures via `SafetyGuards.sanitizeDiagnosticText`.

### Don't:
- **Don't** import web clay grain, CSS bevel shadows, or custom `.woff2` fonts into native iOS/iPadOS SwiftUI views, and never add `url(` calls, `@import`, or JavaScript to `site/styles.css`.
- **Don't** offer `Move Original to Recently Deleted` without a valid `VerifiedSaveReceipt`, or allow trimmed-video original deletion without the Critical-tier second confirmation dialog.
- **Don't** leave a newly chosen Similar-photo keeper queued for deletion when `Keep This One` is tapped—always unqueue the new keeper and reparent remaining queued duplicates.
- **Don't** auto-restart background-interrupted encodes silently on foreground return; always surface explicit user-controlled `Resume` / `Retry` and `Cancel` actions.
- **Don't** place `$0.99` currency prices or blocked third-party trademarks inside App Store metadata or screenshot frames (`docs/APP-STORE.md`).
