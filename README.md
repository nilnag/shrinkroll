<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="docs/art/repo-banner-dark.svg">
    <source media="(prefers-color-scheme: light)" srcset="docs/art/repo-banner-light.svg">
    <img src="docs/art/repo-banner-light.svg" alt="Shrinkroll — Local-only video and photo compression. Zero tracking.">
  </picture>
</p>

# Shrinkroll

**Shrinkroll** is an honest, **$0.99 paid-upfront** open-source iPhone and iPad app from [**Nil Nag**](https://nilnag.github.io/) for shrinking oversized videos and photos on-device and triaging your camera roll safely.

- **Zero ads, zero analytics, zero accounts, zero developer servers.**
- **App Store privacy label:** `Data Not Collected` (all compression runs on-device; optional iCloud Photo downloads use only Apple's Photos framework after explicit user consent).
- **Safe deletion:** Originals move only to iOS's 30-day **Recently Deleted** album—and only after the newly saved `PHAsset` is re-fetched and verified.
- **Website & docs:** [nilnag.github.io/shrinkroll/](https://nilnag.github.io/shrinkroll/) · **Support:** `nilnag@stevenhay.com`

## Build & Test

Requires Xcode with Swift 6 support. Build and cache products live outside the repository under `~/Library/Developer/Projects/Shrinkroll/`.

```sh
# Deterministic Swift 6 core tests + Python project-generator tests
bash test.sh

# Debug Simulator build + basic bundle signing/structure check (check_signing.py --basic)
bash build.sh

# Release device compile check (unsigned)
bash build.sh --release

# Generate team-agnostic Xcode project (never hand-edit Shrinkroll.xcodeproj)
python3 generate_project.py --bundle-id local.nilnag.shrinkroll.app

# Release archive (add --upload for TestFlight / App Store Connect)
bash archive-testflight.sh TEAM_ID com.example.shrinkroll 1
```

## License & Contributor Grant

Source code is licensed under the **GNU Affero General Public License v3.0 (AGPL-3.0)** — see [`LICENSE`](LICENSE). Branding assets in `site/`, `Assets.xcassets/AppIcon.appiconset/`, `docs/art/`, `docs/screenshots/`, and `scripts/generate_art.py` are excluded from AGPL-3.0, licensed under **CC BY-NC-ND 4.0** (see each folder's `LICENSE`, and [`docs/art/LICENSE`](docs/art/LICENSE) for `scripts/generate_art.py`), and all trademark rights in **Nil Nag** and **Shrinkroll** names and logos are separately reserved. Official App Store releases are distributed by **Nil Nag** under Apple's Standard EULA (and official Google Play releases under our store terms).

By submitting a pull request or patch to this repository, you certify that you have the right to submit the work and you grant **Nil Nag** a perpetual, worldwide, non-exclusive, royalty-free copyright license to use, modify, sublicense, and distribute your contribution under GNU AGPL-3.0 and in official store releases distributed under Apple's Standard EULA and Google Play terms.

*Note: External code pull requests are held until a qualified IP attorney completes final review of the contributor grant above. Bug reports and design feedback are always welcome.*
