#!/usr/bin/env python3
"""
Deterministic Take C Dual-Firing Clay brand artwork, app icons, banners,
universal header, and App Store screenshot framing generator for Shrinkroll
(nilnag/shrinkroll).

Zero third-party Python dependencies. Uses Google Chrome headless + ImageMagick.
"""

from __future__ import annotations

import argparse
import base64
import html
import math
import re
import shutil
import struct
import subprocess
import sys
import tempfile
import zlib
from pathlib import Path

SCRIPT_DIR = Path(__file__).resolve().parent
REPO_ROOT = SCRIPT_DIR.parent

DISPLAY = "'Epilogue', -apple-system, BlinkMacSystemFont, 'SF Pro Display', 'Segoe UI', Helvetica, Arial, sans-serif"
BODY = "'Work Sans', -apple-system, BlinkMacSystemFont, 'SF Pro Text', 'Segoe UI', Helvetica, Arial, sans-serif"

PALETTES = {
    "light": {
        "frame": "#F3EAE0",
        "slab": "#E8DDD0",
        "well": "#DDD0C0",
        "border": "#CBBBA8",
        "catchlight": "#FFFAF2",
        "catchlight_op": "0.78",
        "ink": "#1B1512",
        "muted": "#544840",
        "accent": "#8C3B08",
        "jade": "#0D5E43",
        "arc_groove": "#E4D7C8",
        "arc_ridge": "#F7EFE7",
        "tile_bg_a": "#F5ECE1",
        "tile_bg_b": "#E6D9C8",
        "tile_border": "#C5B49F",
        "outer_slab": "#B85214",
        "outer_bevel": "#DF8142",
        "inner_slab": "#8C3B08",
        "inner_bevel": "#C96821",
        "inner_groove": "#6B2800",
        "notch_fill": "#0D5E43",
        "notch_bevel": "#2B9F78",
        "notch_check": "#FFF9F2",
        "shadow": "#2A1C12",
        "shadow_op": "0.16",
    },
    "dark": {
        "frame": "#171412",
        "slab": "#221D19",
        "well": "#110E0D",
        "border": "#2E2722",
        "catchlight": "#F4EFE8",
        "catchlight_op": "0.09",
        "ink": "#F4EFE8",
        "muted": "#B5AAA0",
        "accent": "#E89B54",
        "jade": "#53CFA0",
        "arc_groove": "#0E0C0A",
        "arc_ridge": "#2A241F",
        "tile_bg_a": "#211C18",
        "tile_bg_b": "#13100E",
        "tile_border": "#362E28",
        "outer_slab": "#B85A19",
        "outer_bevel": "#E89B54",
        "inner_slab": "#E89B54",
        "inner_bevel": "#FFB878",
        "inner_groove": "#9C4A10",
        "notch_fill": "#53CFA0",
        "notch_bevel": "#95E5C6",
        "notch_check": "#110E0D",
        "shadow": "#070504",
        "shadow_op": "0.56",
    },
}

ICON_THEMES = {
    "light": {
        "bg_a": "#F5ECE1",
        "bg_mid": "#EFE5D8",
        "bg_b": "#E4D6C5",
        "flat_bg": "#EFE5D8",
        "rim": "#FFFDF9",
        "rim_op": "0.82",
        "outer_slab": "#B85214",
        "outer_bevel": "#E08244",
        "inner_slab": "#8C3B08",
        "inner_bevel": "#C96821",
        "inner_groove": "#6B2800",
        "notch_fill": "#0D5E43",
        "notch_bevel": "#2B9F78",
        "notch_check": "#FFF9F2",
        "shadow": "#2A1C12",
        "shadow_op": "0.18",
        "aria": "Shrinkroll app icon (Warm Buff Slip light)",
    },
    "dark": {
        "bg_a": "#221D19",
        "bg_mid": "#171412",
        "bg_b": "#110E0D",
        "flat_bg": "#171412",
        "rim": "#F4EFE8",
        "rim_op": "0.10",
        "outer_slab": "#B85A19",
        "outer_bevel": "#F09A4F",
        "inner_slab": "#E89B54",
        "inner_bevel": "#FFB878",
        "inner_groove": "#8C3B08",
        "notch_fill": "#53CFA0",
        "notch_bevel": "#95E5C6",
        "notch_check": "#110E0D",
        "shadow": "#050403",
        "shadow_op": "0.62",
        "aria": "Shrinkroll app icon (Smoke-Fired Blackware dark)",
    },
    "tinted": {
        "bg_a": "#1A1A1A",
        "bg_mid": "#121212",
        "bg_b": "#0C0C0C",
        "flat_bg": "#121212",
        "rim": "#FFFFFF",
        "rim_op": "0.08",
        "outer_slab": "#5C5C5C",
        "outer_bevel": "#7D7D7D",
        "inner_slab": "#BCBCBC",
        "inner_bevel": "#E2E2E2",
        "inner_groove": "#6E6E6E",
        "notch_fill": "#FFFFFF",
        "notch_bevel": "#FFFFFF",
        "notch_check": "#121212",
        "shadow": "#000000",
        "shadow_op": "0.52",
        "aria": "Shrinkroll app icon (monochrome tinted)",
    },
}

SCREENSHOT_SLIDES = [
    (
        "01",
        "hero",
        "hero",
        "Shrink 4K Videos Locally",
        "Chat & Email size presets · 0 bytes uploaded · Illustrative sample",
    ),
    (
        "02",
        "videos",
        "largest",
        "Find Space Hogs Fast",
        "Ranked largest first in decimal MB/GB · Cloud items clearly marked",
    ),
    (
        "03",
        "trust",
        "trust",
        "Open Source. Zero Tracking.",
        "GNU AGPL-3.0 source · Data Not Collected · No ads or accounts",
    ),
    (
        "04",
        "triage",
        "triage",
        "Clear Old Screenshots Safely",
        "Month-by-month triage · 30-day Recently Deleted recovery",
    ),
    (
        "05",
        "verified",
        "verified",
        "Checks Copy Before Delete",
        "Verifies duration, audio, dates & albums before moving originals",
    ),
]


def find_browser() -> str:
    for candidate in (
        "/Applications/Google Chrome.app/Contents/MacOS/Google Chrome",
        "/Applications/Chromium.app/Contents/MacOS/Chromium",
        shutil.which("google-chrome"),
        shutil.which("chromium"),
    ):
        if candidate and Path(candidate).exists():
            return candidate
    raise SystemExit("Chrome or Chromium is required to rasterize artwork.")


def find_magick() -> str:
    magick = shutil.which("magick") or "/run/current-system/sw/bin/magick"
    if not Path(magick).exists():
        raise SystemExit("ImageMagick (magick) is required to export opaque sRGB PNGs.")
    return magick


def verify_github_svg_csp(svg_text: str, label: str) -> None:
    scrubbed = svg_text.replace('xmlns="http://www.w3.org/2000/svg"', "").lower()
    for token in ("<script", "<style", "@import", "http://", "https://", "<image", "<foreignobject", "data:"):
        if token in scrubbed:
            raise ValueError(f"{label} violates GitHub SVG CSP (found {token!r})")
    if re.search(r"\bon[a-z]+\s*=", scrubbed):
        raise ValueError(f"{label} violates GitHub SVG CSP (found inline event handler)")
    if 'role="img"' not in svg_text or 'aria-label="' not in svg_text:
        raise ValueError(f"{label} must declare role=\"img\" and aria-label")


def _pottery_arc_path(cx: float, cy: float, radius: float, start_deg: float, end_deg: float) -> str:
    a0 = math.radians(start_deg)
    a1 = math.radians(end_deg)
    x0 = cx + radius * math.cos(a0)
    y0 = cy + radius * math.sin(a0)
    x1 = cx + radius * math.cos(a1)
    y1 = cy + radius * math.sin(a1)
    large_arc = 1 if (end_deg - start_deg) > 180 else 0
    return f"M {x0:.2f} {y0:.2f} A {radius:.2f} {radius:.2f} 0 {large_arc} 1 {x1:.2f} {y1:.2f}"


def blind_embossed_pottery_arcs(
    cx: float,
    cy: float,
    radii: tuple[float, ...],
    groove_hex: str,
    ridge_hex: str,
    stroke_w: float = 1.4,
    offset: float = 0.85,
) -> str:
    """Four-quadrant shattered pottery rim arcs under 135-degree top-left kiln lighting."""
    quadrants = ((43, 117), (133, 207), (223, 297), (313, 387))
    groove_paths: list[str] = []
    ridge_paths: list[str] = []
    for r in radii:
        for s_deg, e_deg in quadrants:
            groove_paths.append(_pottery_arc_path(cx - offset, cy - offset, r, s_deg, e_deg))
            ridge_paths.append(_pottery_arc_path(cx + offset, cy + offset, r, s_deg, e_deg))
    g_d = " ".join(groove_paths)
    r_d = " ".join(ridge_paths)
    return (
        f'<path d="{g_d}" fill="none" stroke="{groove_hex}" stroke-width="{stroke_w:.2f}" stroke-linecap="round"/>'
        f'<path d="{r_d}" fill="none" stroke="{ridge_hex}" stroke-width="{stroke_w:.2f}" stroke-linecap="round"/>'
    )


def shrinkroll_glyph_paths(
    outer_slab: str,
    outer_bevel: str,
    inner_slab: str,
    inner_bevel: str,
    inner_groove: str,
    notch_fill: str,
    notch_bevel: str,
    notch_check: str,
    shadow: str,
    shadow_op: str,
) -> str:
    """Take C Shrinkroll emblem in 1024x1024 local space:
    Two embossed Fired Terracotta stepped compression slabs converging around
    a crisp verified Onyina Jade 45-degree corner notch.
    """
    outer_d = (
        "M 264 176 H 660 A 80 80 0 0 1 740 256 V 544 "
        "L 544 740 H 256 A 80 80 0 0 1 176 660 V 264 A 88 88 0 0 1 264 176 Z"
    )
    inner_d = (
        "M 364 300 H 644 A 68 68 0 0 1 712 368 V 566 "
        "L 566 712 H 368 A 68 68 0 0 1 300 644 V 364 A 64 64 0 0 1 364 300 Z"
    )
    return f"""
    <g transform="translate(10 14)" opacity="{shadow_op}">
      <path d="{outer_d}" fill="{shadow}"/>
      <rect x="634" y="634" width="184" height="184" rx="34" transform="rotate(45 726 726)" fill="{shadow}"/>
    </g>
    <path d="{outer_d}" fill="{outer_slab}" stroke="{outer_bevel}" stroke-width="6"/>
    <path d="M 190 640 V 264 A 76 76 0 0 1 266 188 H 652"
          fill="none" stroke="{outer_bevel}" stroke-width="10" stroke-linecap="round" stroke-opacity="0.88"/>

    <g transform="translate(8 12)" opacity="{shadow_op}">
      <path d="{inner_d}" fill="{shadow}"/>
    </g>
    <path d="{inner_d}" fill="{inner_slab}" stroke="{inner_bevel}" stroke-width="6"/>
    <path d="M 312 630 V 366 A 54 54 0 0 1 366 312 H 634"
          fill="none" stroke="{inner_bevel}" stroke-width="10" stroke-linecap="round" stroke-opacity="0.92"/>

    <path d="M 418 418 L 548 548 M 548 456 V 548 H 456"
          fill="none" stroke="{inner_groove}" stroke-width="28" stroke-linecap="round" stroke-linejoin="round" stroke-opacity="0.52"/>
    <path d="M 414 414 L 544 544 M 544 452 V 544 H 452"
          fill="none" stroke="{inner_bevel}" stroke-width="22" stroke-linecap="round" stroke-linejoin="round" stroke-opacity="0.86"/>

    <rect x="634" y="634" width="184" height="184" rx="34" transform="rotate(45 726 726)"
          fill="{notch_fill}" stroke="{notch_bevel}" stroke-width="7"/>
    <path d="M 684 728 L 714 758 L 774 696"
          fill="none" stroke="{notch_check}" stroke-width="26" stroke-linecap="round" stroke-linejoin="round"/>"""


def shrinkroll_tile_svg(
    x: float,
    y: float,
    size: float,
    grad_id: str,
    p: dict[str, str],
    radius_ratio: float = 0.225,
) -> str:
    rx = size * radius_ratio
    scale = size / 1024.0
    glyph = shrinkroll_glyph_paths(
        p["outer_slab"],
        p["outer_bevel"],
        p["inner_slab"],
        p["inner_bevel"],
        p["inner_groove"],
        p["notch_fill"],
        p["notch_bevel"],
        p["notch_check"],
        p["shadow"],
        p["shadow_op"],
    )
    return (
        f'<rect x="{x:.2f}" y="{y:.2f}" width="{size:.2f}" height="{size:.2f}" '
        f'rx="{rx:.2f}" fill="url(#{grad_id})" stroke="{p["tile_border"]}" stroke-width="1.4"/>'
        f'<g transform="translate({x:.2f} {y:.2f}) scale({scale:.6f})">{glyph}</g>'
    )


def build_app_icon_svg(variant: str) -> str:
    t = ICON_THEMES[variant]
    glyph = shrinkroll_glyph_paths(
        t["outer_slab"],
        t["outer_bevel"],
        t["inner_slab"],
        t["inner_bevel"],
        t["inner_groove"],
        t["notch_fill"],
        t["notch_bevel"],
        t["notch_check"],
        t["shadow"],
        t["shadow_op"],
    )
    return f"""<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 1024 1024" width="1024" height="1024" role="img" aria-label="{t["aria"]}">
  <defs>
    <linearGradient id="ic-bg-{variant}" x1="0%" y1="0%" x2="100%" y2="100%">
      <stop offset="0%" stop-color="{t["bg_a"]}"/>
      <stop offset="52%" stop-color="{t["bg_mid"]}"/>
      <stop offset="100%" stop-color="{t["bg_b"]}"/>
    </linearGradient>
    <linearGradient id="ic-rim-{variant}" x1="0%" y1="0%" x2="80%" y2="80%">
      <stop offset="0%" stop-color="{t["rim"]}" stop-opacity="{t["rim_op"]}"/>
      <stop offset="55%" stop-color="{t["rim"]}" stop-opacity="0"/>
    </linearGradient>
  </defs>
  <rect x="0" y="0" width="1024" height="1024" fill="url(#ic-bg-{variant})"/>
  <rect x="18" y="18" width="988" height="988" rx="212" fill="none" stroke="url(#ic-rim-{variant})" stroke-width="8"/>
  {glyph}
</svg>
"""


def build_repo_banner_svg(mode: str) -> str:
    p = PALETTES[mode]
    tile = shrinkroll_tile_svg(60, 52, 96, f"tile-{mode}", p, 0.23)
    arcs = blind_embossed_pottery_arcs(
        1116,
        136,
        (92, 138, 184, 230, 276),
        p["arc_groove"],
        p["arc_ridge"],
        stroke_w=1.5,
        offset=0.9,
    )
    return f"""<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 1280 280" width="1280" height="280" role="img" aria-label="Shrinkroll — Local-only video and photo compression by Nil Nag. Zero tracking.">
  <defs>
    <clipPath id="card-clip-{mode}">
      <rect x="12" y="12" width="1256" height="256" rx="14"/>
    </clipPath>
    <linearGradient id="tile-{mode}" x1="0%" y1="0%" x2="100%" y2="100%">
      <stop offset="0%" stop-color="{p["tile_bg_a"]}"/>
      <stop offset="100%" stop-color="{p["tile_bg_b"]}"/>
    </linearGradient>
  </defs>
  <rect x="0" y="0" width="1280" height="280" fill="{p["frame"]}"/>
  <g clip-path="url(#card-clip-{mode})">
    <rect x="12" y="12" width="1256" height="256" fill="{p["slab"]}"/>
    {arcs}
    <line x1="13" y1="13" x2="1267" y2="13" stroke="{p["catchlight"]}" stroke-opacity="{p["catchlight_op"]}" stroke-width="1.5"/>
  </g>
  <rect x="12" y="12" width="1256" height="256" rx="14" fill="none" stroke="{p["border"]}" stroke-width="1.4"/>

  {tile}
  <text x="180" y="102" font-family="{DISPLAY}" font-size="54" font-weight="700" fill="{p["ink"]}" letter-spacing="-1.3">Shrinkroll</text>
  <text x="182" y="138" font-family="{BODY}" font-size="21" font-weight="600" fill="{p["accent"]}">Local-only video &amp; photo compression. Zero tracking.</text>

  <rect x="60" y="180" width="760" height="46" rx="8" fill="{p["well"]}" stroke="{p["border"]}" stroke-width="1.1"/>
  <circle cx="84" cy="203" r="5" fill="{p["jade"]}"/>
  <text x="100" y="209" font-family="{BODY}" font-size="16" font-weight="600" fill="{p["ink"]}">$0.99 once  ·  Data Not Collected  ·  AGPL-3.0 source  ·  Share Copy &amp; Verified Save</text>
</svg>
"""


def build_social_preview_svg() -> str:
    p = PALETTES["light"]
    tile = shrinkroll_tile_svg(108, 108, 112, "sp-tile", p, 0.23)
    arcs = blind_embossed_pottery_arcs(
        1048,
        296,
        (130, 192, 254, 316, 378),
        p["arc_groove"],
        p["arc_ridge"],
        stroke_w=1.8,
        offset=1.0,
    )
    return f"""<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 1280 640" width="1280" height="640" role="img" aria-label="Shrinkroll — Honest $0.99 open-source on-device video and photo compressor by Nil Nag.">
  <defs>
    <clipPath id="sp-clip">
      <rect x="56" y="56" width="1168" height="528" rx="18"/>
    </clipPath>
    <linearGradient id="sp-tile" x1="0%" y1="0%" x2="100%" y2="100%">
      <stop offset="0%" stop-color="{p["tile_bg_a"]}"/>
      <stop offset="100%" stop-color="{p["tile_bg_b"]}"/>
    </linearGradient>
  </defs>
  <rect x="0" y="0" width="1280" height="640" fill="{p["frame"]}"/>
  <g clip-path="url(#sp-clip)">
    <rect x="56" y="56" width="1168" height="528" fill="{p["slab"]}"/>
    {arcs}
    <line x1="57" y1="57" x2="1223" y2="57" stroke="{p["catchlight"]}" stroke-opacity="{p["catchlight_op"]}" stroke-width="2"/>
  </g>
  <rect x="56" y="56" width="1168" height="528" rx="18" fill="none" stroke="{p["border"]}" stroke-width="1.6"/>

  {tile}
  <text x="108" y="316" font-family="{DISPLAY}" font-size="88" font-weight="700" fill="{p["ink"]}" letter-spacing="-2.2">Shrinkroll</text>
  <text x="110" y="378" font-family="{BODY}" font-size="32" font-weight="600" fill="{p["accent"]}">On-device video &amp; photo compressor by Nil Nag.</text>
  <text x="110" y="426" font-family="{BODY}" font-size="24" font-weight="500" fill="{p["muted"]}">Share Copy (10 MB / 25 MB, GPS stripped) · Verified Save &amp; Free Space</text>

  <rect x="108" y="468" width="768" height="62" rx="10" fill="{p["well"]}" stroke="{p["border"]}" stroke-width="1.4"/>
  <circle cx="140" cy="499" r="6.5" fill="{p["jade"]}"/>
  <text x="160" y="507" font-family="{BODY}" font-size="22" font-weight="600" fill="{p["ink"]}">$0.99 paid upfront · Data Not Collected · AGPL-3.0 · nilnag.github.io</text>
</svg>
"""


def build_universal_header_svg() -> str:
    """Full-bleed 16:9 Take C Smoke-Fired Blackware editorial key art (5244x2950, zero text/UI/borders)."""
    t = ICON_THEMES["dark"]
    glyph = shrinkroll_glyph_paths(
        t["outer_slab"],
        t["outer_bevel"],
        t["inner_slab"],
        t["inner_bevel"],
        t["inner_groove"],
        t["notch_fill"],
        t["notch_bevel"],
        t["notch_check"],
        t["shadow"],
        t["shadow_op"],
    )
    arcs = blind_embossed_pottery_arcs(
        2622,
        1475,
        (660, 880, 1120, 1380, 1680, 2020, 2400),
        "#0E0C0A",
        "#27211C",
        stroke_w=4.5,
        offset=2.5,
    )
    return f"""<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 5244 2950" width="5244" height="2950" role="img" aria-label="Shrinkroll Take C Dual-Firing Clay editorial key art">
  <defs>
    <linearGradient id="uh-bg" x1="0%" y1="0%" x2="100%" y2="100%">
      <stop offset="0%" stop-color="#221D19"/>
      <stop offset="52%" stop-color="#171412"/>
      <stop offset="100%" stop-color="#110E0D"/>
    </linearGradient>
    <radialGradient id="uh-kiln" cx="32%" cy="24%" r="58%">
      <stop offset="0%" stop-color="#E89B54" stop-opacity="0.16"/>
      <stop offset="100%" stop-color="#E89B54" stop-opacity="0"/>
    </radialGradient>
    <radialGradient id="uh-jade" cx="72%" cy="78%" r="52%">
      <stop offset="0%" stop-color="#53CFA0" stop-opacity="0.14"/>
      <stop offset="100%" stop-color="#53CFA0" stop-opacity="0"/>
    </radialGradient>
  </defs>
  <rect x="0" y="0" width="5244" height="2950" fill="url(#uh-bg)"/>
  <rect x="0" y="0" width="5244" height="2950" fill="url(#uh-kiln)"/>
  <rect x="0" y="0" width="5244" height="2950" fill="url(#uh-jade)"/>
  {arcs}
  <g transform="translate(1854 707) scale(1.5)">{glyph}</g>
</svg>
"""


def build_framed_screenshot_html(
    device: str,
    headline: str,
    subhead: str,
    b64_png: str,
    logical_w: int,
    logical_h: int,
) -> str:
    h_esc = html.escape(headline)
    s_esc = html.escape(subhead)
    if device == "iphone":
        pad_top, pad_x, pad_bot = 48, 36, 34
        h_size, s_size, gap = 42, 19, 10
        bezel_pad, bezel_r, screen_r = 12, 54, 44
        frame_w, frame_h = 440, 954
    else:
        pad_top, pad_x, pad_bot = 64, 60, 44
        h_size, s_size, gap = 54, 24, 14
        bezel_pad, bezel_r, screen_r = 16, 40, 26
        frame_w, frame_h = 816, 1088
    return f"""<!DOCTYPE html>
<html><head><meta charset="utf-8"><style>
*{{box-sizing:border-box;}}
html,body{{margin:0;padding:0;width:{logical_w}px;height:{logical_h}px;overflow:hidden;
  background:
    radial-gradient(ellipse 85% 45% at 22% 10%, rgba(232,155,84,0.16), transparent 70%),
    radial-gradient(ellipse 75% 45% at 82% 88%, rgba(83,207,160,0.14), transparent 70%),
    linear-gradient(155deg, #221D19 0%, #171412 100%);
  font-family:{DISPLAY};color:#F4EFE8;}}
.stage{{width:100%;height:100%;display:flex;flex-direction:column;align-items:center;
  justify-content:space-between;gap:24px;padding:{pad_top}px {pad_x}px {pad_bot}px;}}
.copy{{text-align:center;max-width:94%;margin-bottom:4px;}}
h1{{margin:0 0 {gap}px;font-size:{h_size}px;line-height:1.08;font-weight:750;
  letter-spacing:-0.025em;color:#F4EFE8;}}
p{{margin:0;font-family:{BODY};font-size:{s_size}px;line-height:1.35;font-weight:500;
  color:#E89B54;}}
.bezel{{width:{frame_w + bezel_pad * 2}px;height:{frame_h + bezel_pad * 2}px;
  padding:{bezel_pad}px;border-radius:{bezel_r}px;
  background:linear-gradient(160deg, #352D27 0%, #14110F 48%, #26201C 100%);
  box-shadow:0 0 0 1px rgba(244,239,232,0.18), 0 28px 64px rgba(5,4,3,0.68),
             inset 0 0 0 1px rgba(244,239,232,0.08);
  display:flex;align-items:center;justify-content:center;}}
.screen{{width:{frame_w}px;height:{frame_h}px;border-radius:{screen_r}px;overflow:hidden;
  background:#110E0D;display:flex;align-items:center;justify-content:center;}}
.screen img{{width:100%;height:100%;object-fit:contain;display:block;}}
</style></head><body>
<div class="stage">
  <div class="copy"><h1>{h_esc}</h1><p>{s_esc}</p></div>
  <div class="bezel"><div class="screen"><img src="data:image/png;base64,{b64_png}" alt=""/></div></div>
</div>
</body></html>"""


PNG_SIG = b"\x89PNG\r\n\x1a\n"
FORBIDDEN_PNG_CHUNKS = frozenset({b"tRNS", b"tEXt", b"zTXt", b"iTXt", b"eXIf", b"tIME"})


def ensure_srgb_png_chunk(png_path: Path) -> None:
    """Validate opaque RGB/gray PNG with no metadata/alpha chunks and ensure an sRGB chunk."""
    raw = png_path.read_bytes()
    if not raw.startswith(PNG_SIG):
        raise SystemExit(f"Invalid PNG signature in {png_path}")
    pos = len(PNG_SIG)
    chunks: list[tuple[bytes, bytes, bytes]] = []
    has_srgb = False
    while pos < len(raw):
        length, ctype = struct.unpack(">I4s", raw[pos : pos + 8])
        end = pos + 8 + length + 4
        if end > len(raw):
            raise SystemExit(f"Truncated PNG chunk {ctype!r} in {png_path}")
        data = raw[pos + 8 : pos + 8 + length]
        full = raw[pos:end]
        pos = end
        if ctype in FORBIDDEN_PNG_CHUNKS:
            raise SystemExit(f"Forbidden PNG chunk {ctype!r} present in {png_path}")
        if ctype == b"IHDR":
            if length != 13 or data[9] not in (0, 2):
                raise SystemExit(f"Non-opaque or invalid IHDR in {png_path}")
        elif ctype == b"sRGB":
            has_srgb = True
        chunks.append((ctype, data, full))
    if not chunks or chunks[0][0] != b"IHDR" or chunks[-1][0] != b"IEND":
        raise SystemExit(f"Invalid IHDR/IEND framing in {png_path}")
    if has_srgb:
        return
    srgb_payload = b"\x00"  # Perceptual rendering intent
    srgb_crc = zlib.crc32(b"sRGB" + srgb_payload) & 0xFFFFFFFF
    srgb_chunk = struct.pack(">I4s", 1, b"sRGB") + srgb_payload + struct.pack(">I", srgb_crc)
    rebuilt = PNG_SIG + chunks[0][2] + srgb_chunk + b"".join(c[2] for c in chunks[1:])
    png_path.write_bytes(rebuilt)


def render_html_to_opaque_png(
    browser: str,
    magick: str,
    html_content: str,
    png_out: Path,
    width: int,
    height: int,
    bg_hex: str,
    scale: int = 1,
) -> None:
    png_out.parent.mkdir(parents=True, exist_ok=True)
    logical_w = width // scale
    logical_h = height // scale
    with tempfile.TemporaryDirectory() as td:
        td_path = Path(td)
        html_path = td_path / "render.html"
        raw_png = td_path / "raw.png"
        html_path.write_text(html_content, encoding="utf-8")
        cmd = [
            browser,
            "--headless=new",
            "--disable-gpu",
            "--no-sandbox",
            "--hide-scrollbars",
            f"--force-device-scale-factor={scale}",
            f"--window-size={logical_w},{logical_h}",
            f"--screenshot={raw_png}",
            f"file://{html_path}",
        ]
        subprocess.run(cmd, check=True, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
        subprocess.run(
            [
                magick,
                str(raw_png),
                "-background",
                bg_hex,
                "-alpha",
                "remove",
                "-alpha",
                "off",
                "-colorspace",
                "sRGB",
                "-resize",
                f"{width}x{height}!",
                "-define",
                "png:exclude-chunk=date,time,tEXt,zTXt,iTXt,eXIf,pHYs,bKGD,tIME,gAMA,cHRM",
                "-define",
                "png:include-chunk=sRGB",
                f"PNG24:{png_out}",
            ],
            check=True,
        )
        ensure_srgb_png_chunk(png_out)


def render_svg_to_opaque_png(
    browser: str,
    magick: str,
    svg_content: str,
    png_out: Path,
    width: int,
    height: int,
    bg_hex: str,
    scale: int = 1,
) -> None:
    logical_w = width // scale
    logical_h = height // scale
    doc = (
        f'<!DOCTYPE html><html><head><meta charset="utf-8"><style>'
        f"html,body{{margin:0;padding:0;width:{logical_w}px;height:{logical_h}px;"
        f"overflow:hidden;background:{bg_hex};}}"
        f"svg{{display:block;width:{logical_w}px;height:{logical_h}px;}}"
        f"</style></head><body>{svg_content}</body></html>"
    )
    render_html_to_opaque_png(browser, magick, doc, png_out, width, height, bg_hex, scale=scale)


def generate_brand_art(browser: str, magick: str, root: Path) -> None:
    icon_dir = root / "Assets.xcassets" / "AppIcon.appiconset"
    art_dir = root / "docs" / "art"
    shots_dir = root / "docs" / "screenshots"
    site_dir = root / "site"
    preview_dir = root / ".previews"
    for d in (icon_dir, art_dir, shots_dir, site_dir, preview_dir):
        d.mkdir(parents=True, exist_ok=True)

    light_icon_svg = ""
    for variant in ("light", "dark", "tinted"):
        svg = build_app_icon_svg(variant)
        if variant == "light":
            light_icon_svg = svg
        out = icon_dir / f"icon-{variant}-1024.png"
        render_svg_to_opaque_png(
            browser, magick, svg, out, 1024, 1024, ICON_THEMES[variant]["flat_bg"]
        )
        print(f"Generated {out.relative_to(root)} (1024x1024)")

    site_icon = site_dir / "icon.png"
    render_svg_to_opaque_png(
        browser, magick, light_icon_svg, site_icon, 512, 512, ICON_THEMES["light"]["flat_bg"]
    )
    print(f"Generated {site_icon.relative_to(root)} (512x512)")

    for mode in ("light", "dark"):
        svg = build_repo_banner_svg(mode)
        verify_github_svg_csp(svg, f"repo-banner-{mode}.svg")
        svg_path = art_dir / f"repo-banner-{mode}.svg"
        svg_path.write_text(svg, encoding="utf-8")
        prev_path = preview_dir / f"repo-banner-{mode}.png"
        render_svg_to_opaque_png(
            browser, magick, svg, prev_path, 1280, 280, PALETTES[mode]["frame"]
        )
        print(f"Generated {svg_path.relative_to(root)} + {prev_path.relative_to(root)}")

    social_svg = build_social_preview_svg()
    social_out = art_dir / "social-preview-shrinkroll.png"
    render_svg_to_opaque_png(browser, magick, social_svg, social_out, 1280, 640, "#F3EAE0")
    og_out = site_dir / "og-image.png"
    shutil.copyfile(social_out, og_out)
    print(f"Generated {social_out.relative_to(root)} + {og_out.relative_to(root)} (1280x640)")

    uh_svg = build_universal_header_svg()
    uh_out = shots_dir / "universal-header-16x9.png"
    render_svg_to_opaque_png(browser, magick, uh_svg, uh_out, 5244, 2950, "#171412", scale=2)
    print(f"Generated {uh_out.relative_to(root)} (5244x2950)")


def frame_screenshots(browser: str, magick: str, raw_dir: Path, root: Path) -> None:
    if not raw_dir.is_dir():
        raise SystemExit(f"Raw screenshot directory does not exist: {raw_dir}")

    expected: list[Path] = []
    for _, raw_screen, _, _, _ in SCREENSHOT_SLIDES:
        expected.append(raw_dir / f"iphone-{raw_screen}.png")
        expected.append(raw_dir / f"ipad-{raw_screen}.png")
    missing = [p.name for p in expected if not p.is_file()]
    if missing:
        raise SystemExit(
            f"Missing required raw screenshot(s) in {raw_dir}: {', '.join(missing)}"
        )

    shots_dir = root / "docs" / "screenshots"
    web_dir = root / "site" / "screenshots"
    shots_dir.mkdir(parents=True, exist_ok=True)
    web_dir.mkdir(parents=True, exist_ok=True)

    for idx, raw_screen, out_slug, headline, subhead in SCREENSHOT_SLIDES:
        iphone_b64 = base64.b64encode((raw_dir / f"iphone-{raw_screen}.png").read_bytes()).decode("ascii")
        iphone_html = build_framed_screenshot_html("iphone", headline, subhead, iphone_b64, 603, 1311)
        iphone_out = shots_dir / f"iphone-medium-{idx}-{out_slug}.png"
        render_html_to_opaque_png(
            browser, magick, iphone_html, iphone_out, 1206, 2622, "#171412", scale=2
        )
        web_out = web_dir / f"{idx}-{out_slug}.png"
        subprocess.run(
            [
                magick,
                str(iphone_out),
                "-background",
                "#171412",
                "-alpha",
                "remove",
                "-alpha",
                "off",
                "-colorspace",
                "sRGB",
                "-filter",
                "Lanczos",
                "-resize",
                "603x1311!",
                "-define",
                "png:exclude-chunk=date,time,tEXt,zTXt,iTXt,eXIf,pHYs,bKGD,tIME,gAMA,cHRM",
                "-define",
                "png:include-chunk=sRGB",
                f"PNG24:{web_out}",
            ],
            check=True,
        )
        ensure_srgb_png_chunk(web_out)
        print(f"Framed {iphone_out.relative_to(root)} (1206x2622) + {web_out.relative_to(root)} (603x1311)")

        ipad_b64 = base64.b64encode((raw_dir / f"ipad-{raw_screen}.png").read_bytes()).decode("ascii")
        ipad_html = build_framed_screenshot_html("ipad", headline, subhead, ipad_b64, 1032, 1376)
        ipad_out = shots_dir / f"ipad-13-{idx}-{out_slug}.png"
        render_html_to_opaque_png(
            browser, magick, ipad_html, ipad_out, 2064, 2752, "#171412", scale=2
        )
        print(f"Framed {ipad_out.relative_to(root)} (2064x2752)")


def parse_args(argv: list[str] | None = None) -> argparse.Namespace:
    parser = argparse.ArgumentParser(
        description="Generate deterministic Shrinkroll Take C icons, banners, key art, and framed screenshots."
    )
    parser.add_argument(
        "--frame-screenshots",
        type=Path,
        default=None,
        metavar="RAW_DIR",
        help="Directory containing raw iphone-{hero,videos,trust,triage,verified}.png and ipad-*.png captures.",
    )
    parser.add_argument(
        "--skip-screenshots",
        action="store_true",
        help="Generate brand icons, banners, and social preview art while preserving existing docs/screenshots/.",
    )
    parser.add_argument(
        "--out-root",
        type=Path,
        default=REPO_ROOT,
        help=argparse.SUPPRESS,
    )
    return parser.parse_args(argv)


def main(argv: list[str] | None = None) -> None:
    args = parse_args(argv)
    browser = find_browser()
    magick = find_magick()
    root = args.out_root.resolve()

    if args.frame_screenshots is not None and not args.skip_screenshots:
        frame_screenshots(browser, magick, args.frame_screenshots.resolve(), root)
    else:
        generate_brand_art(browser, magick, root)


if __name__ == "__main__":
    main(sys.argv[1:])
