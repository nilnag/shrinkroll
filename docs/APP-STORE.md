# Shrinkroll — App Store Submission Guide

- **Name:** `Shrinkroll`
- **Subtitle (≤30 chars):** `Open Source. Local Only.` (24 chars — never include prices in subtitles or screenshots per Guideline 2.3.7)
- **Pricing:** Paid Upfront `$0.99` (0 StoreKit code, zero In-App Purchases badge)
- **Bundle ID Default:** `local.nilnag.shrinkroll.app`
- **Privacy Label:** `Data Not Collected`
- **Keywords (≤100 chars):** `video compressor,photo cleaner,compress video,free up space,reduce file size,duplicate,offline`

## Live URLs Required Before Submission

- Support URL: `https://nilnag.github.io/shrinkroll/support.html`
- Privacy Policy URL: `https://nilnag.github.io/shrinkroll/privacy.html`
- Marketing URL: `https://nilnag.github.io/shrinkroll/`
- Direct Contact Email: `nilnag@stevenhay.com`

## App Review Notes Summary

- All compression runs locally on-device with zero accounts, zero sign-in, zero ads, and zero developer servers.
- Optional iCloud Photo downloads occur solely via Apple's Photos framework after explicit user tap (plus cellular confirmation when off Wi-Fi).
- Public PhotoKit APIs only (no private KVC keys).
- Deletions only move originals to iOS's 30-day **Recently Deleted** album after the newly saved copy is re-fetched and verified.

## Screenshot Rules

- Export all screenshots as **opaque sRGB PNGs (`hasAlpha: no`)** — flatten simulator captures before uploading.
- Never display `$0.99` or any currency price inside screenshots.
