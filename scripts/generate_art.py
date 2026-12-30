#!/usr/bin/env python3
"""
Deterministic brand artwork, app icons, banners, universal header, and
App Store screenshot framing generator for Shrinkroll (nilnag/shrinkroll).

Zero third-party Python dependencies. Uses Google Chrome headless + ImageMagick.
"""

from __future__ import annotations

import argparse
import base64
import html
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

SANS = "-apple-system, BlinkMacSystemFont, 'SF Pro Display', 'Segoe UI', Helvetica, Arial, sans-serif"
BODY = "-apple-system, BlinkMacSystemFont, 'SF Pro Text', 'Segoe UI', Helvetica, Arial, sans-serif"
SERIF = "Georgia, 'New York', 'Iowan Old Style', 'Times New Roman', serif"

PALETTES = {
    "light": {
        "frame": "#ffffff",
        "bg_a": "#f1f5f7",
        "bg_b": "#e1e9ee",
        "border": "#c5d1d9",
        "ink": "#151d24",
        "muted": "#3f4f5c",
        "accent": "#1f4e68",
        "pine": "#205a42",
        "pine_bright": "#2f966b",
        "tile_bg_a": "#235975",
        "tile_bg_b": "#153649",
        "tile_fg": "#f6f4ef",
        "tile_accent": "#2f966b",
        "halo": "#1f4e68",
        "halo_opacity": "0.11",
    },
    "dark": {
        "frame": "#0d1117",
        "bg_a": "#10151a",
        "bg_b": "#18232d",
        "border": "#2c3945",
        "ink": "#f1eee8",
        "muted": "#a8b3bd",
        "accent": "#7ab3d4",
        "pine": "#7ac4a1",
        "pine_bright": "#7ac4a1",
        "tile_bg_a": "#1f4e68",
        "tile_bg_b": "#153649",
        "tile_fg": "#f6f4ef",
        "tile_accent": "#7ac4a1",
        "halo": "#7ab3d4",
        "halo_opacity": "0.16",
    },
}

ICON_THEMES = {
    "light": {
        "bg_a": "#235975",
        "bg_b": "#153649",
        "flat_bg": "#173a4e",
        "glow_a": "#7ab3d4",
        "glow_a_op": "0.20",
        "glow_b": "#2f966b",
        "glow_b_op": "0.18",
        "fg": "#f6f4ef",
        "accent": "#2f966b",
        "dot_fill": "#f6f4ef",
        "aria": "Shrinkroll app icon (light)",
    },
    "dark": {
        "bg_a": "#10151a",
        "bg_b": "#18232d",
        "flat_bg": "#10151a",
        "glow_a": "#7ab3d4",
        "glow_a_op": "0.15",
        "glow_b": "#7ac4a1",
        "glow_b_op": "0.13",
        "fg": "#7ab3d4",
        "accent": "#7ac4a1",
        "dot_fill": "#f1eee8",
        "aria": "Shrinkroll app icon (dark)",
    },
    "tinted": {
        "bg_a": "#1a1a1a",
        "bg_b": "#262626",
        "flat_bg": "#1a1a1a",
        "glow_a": "#ffffff",
        "glow_a_op": "0.07",
        "glow_b": "#bdbdbd",
        "glow_b_op": "0.06",
        "fg": "#f2f2f2",
        "accent": "#bdbdbd",
        "dot_fill": "#f2f2f2",
        "aria": "Shrinkroll app icon (tinted)",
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
    for token in ("<script", "@import", "http://", "https://", "<image"):
        if token in scrubbed:
            raise ValueError(f"{label} violates GitHub SVG CSP (found {token!r})")
    if re.search(r"\bon[a-z]+\s*=", scrubbed):
        raise ValueError(f"{label} violates GitHub SVG CSP (found inline event handler)")
    if 'role="img"' not in svg_text or 'aria-label="' not in svg_text:
        raise ValueError(f"{label} must declare role=\"img\" and aria-label")


def shrinkroll_glyph_paths(fg: str, accent: str, dot_fill: str) -> str:
    """Core Shrinkroll mark in 1024x1024 local space (central ~70% safe zone)."""
    return f"""
    <path d="M 160 344 V 288 A 92 92 0 0 1 252 196 H 772 A 92 92 0 0 1 864 288 V 344"
          fill="none" stroke="{fg}" stroke-width="56" stroke-linecap="round" stroke-linejoin="round"/>
    <path d="M 160 680 V 736 A 92 92 0 0 0 252 828 H 772 A 92 92 0 0 0 864 736 V 680"
          fill="none" stroke="{fg}" stroke-width="56" stroke-linecap="round" stroke-linejoin="round"/>
    <path d="M 196 426 L 288 512 L 196 598"
          fill="none" stroke="{fg}" stroke-width="56" stroke-linecap="round" stroke-linejoin="round"/>
    <path d="M 828 426 L 736 512 L 828 598"
          fill="none" stroke="{fg}" stroke-width="56" stroke-linecap="round" stroke-linejoin="round"/>
    <circle cx="512" cy="512" r="126" fill="{accent}" fill-opacity="0.20" stroke="{fg}" stroke-width="34"/>
    <circle cx="512" cy="512" r="70" fill="{accent}"/>
    <circle cx="512" cy="512" r="24" fill="{dot_fill}"/>"""


def shrinkroll_tile_svg(
    x: float,
    y: float,
    size: float,
    grad_id: str,
    fg: str,
    accent: str,
    dot_fill: str,
    radius_ratio: float = 0.23,
) -> str:
    rx = size * radius_ratio
    scale = size / 1024.0
    glyph = shrinkroll_glyph_paths(fg, accent, dot_fill)
    return (
        f'<rect x="{x:.2f}" y="{y:.2f}" width="{size:.2f}" height="{size:.2f}" '
        f'rx="{rx:.2f}" fill="url(#{grad_id})"/>'
        f'<g transform="translate({x:.2f} {y:.2f}) scale({scale:.6f})">{glyph}</g>'
    )


def build_app_icon_svg(variant: str) -> str:
    t = ICON_THEMES[variant]
    glyph = shrinkroll_glyph_paths(t["fg"], t["accent"], t["dot_fill"])
    return f"""<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 1024 1024" width="1024" height="1024" role="img" aria-label="{t["aria"]}">
  <defs>
    <linearGradient id="ic-bg-{variant}" x1="0%" y1="0%" x2="100%" y2="100%">
      <stop offset="0%" stop-color="{t["bg_a"]}"/>
      <stop offset="100%" stop-color="{t["bg_b"]}"/>
    </linearGradient>
    <radialGradient id="ic-ga-{variant}" cx="26%" cy="20%" r="68%">
      <stop offset="0%" stop-color="{t["glow_a"]}" stop-opacity="{t["glow_a_op"]}"/>
      <stop offset="100%" stop-color="{t["glow_a"]}" stop-opacity="0"/>
    </radialGradient>
    <radialGradient id="ic-gb-{variant}" cx="78%" cy="84%" r="58%">
      <stop offset="0%" stop-color="{t["glow_b"]}" stop-opacity="{t["glow_b_op"]}"/>
      <stop offset="100%" stop-color="{t["glow_b"]}" stop-opacity="0"/>
    </radialGradient>
  </defs>
  <rect x="0" y="0" width="1024" height="1024" fill="url(#ic-bg-{variant})"/>
  <rect x="0" y="0" width="1024" height="1024" fill="url(#ic-ga-{variant})"/>
  <rect x="0" y="0" width="1024" height="1024" fill="url(#ic-gb-{variant})"/>
  {glyph}
</svg>
"""


def build_repo_banner_svg(mode: str) -> str:
    p = PALETTES[mode]
    tile = shrinkroll_tile_svg(
        64, 52, 92, f"tile-{mode}", p["tile_fg"], p["tile_accent"], p["tile_fg"], 0.24
    )
    ghost = shrinkroll_glyph_paths(p["accent"], p["pine_bright"], p["bg_a"])
    return f"""<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 1280 280" width="1280" height="280" role="img" aria-label="Shrinkroll — Local-only video and photo compression. Zero tracking.">
  <defs>
    <clipPath id="card-clip-{mode}">
      <rect x="12" y="12" width="1256" height="256" rx="22"/>
    </clipPath>
    <linearGradient id="bg-{mode}" x1="0%" y1="0%" x2="100%" y2="100%">
      <stop offset="0%" stop-color="{p["bg_a"]}"/>
      <stop offset="100%" stop-color="{p["bg_b"]}"/>
    </linearGradient>
    <linearGradient id="tile-{mode}" x1="0%" y1="0%" x2="100%" y2="100%">
      <stop offset="0%" stop-color="{p["tile_bg_a"]}"/>
      <stop offset="100%" stop-color="{p["tile_bg_b"]}"/>
    </linearGradient>
    <radialGradient id="glow-{mode}" cx="84%" cy="18%" r="48%">
      <stop offset="0%" stop-color="{p["halo"]}" stop-opacity="{p["halo_opacity"]}"/>
      <stop offset="100%" stop-color="{p["halo"]}" stop-opacity="0"/>
    </radialGradient>
    <radialGradient id="lake-{mode}" cx="90%" cy="88%" r="44%">
      <stop offset="0%" stop-color="{p["pine"]}" stop-opacity="0.11"/>
      <stop offset="100%" stop-color="{p["pine"]}" stop-opacity="0"/>
    </radialGradient>
  </defs>
  <rect x="0" y="0" width="1280" height="280" fill="{p["frame"]}"/>
  <g clip-path="url(#card-clip-{mode})">
    <rect x="12" y="12" width="1256" height="256" fill="url(#bg-{mode})"/>
    <rect x="12" y="12" width="1256" height="256" fill="url(#glow-{mode})"/>
    <rect x="12" y="12" width="1256" height="256" fill="url(#lake-{mode})"/>
    <g fill="none" stroke="{p["border"]}" stroke-opacity="0.58" stroke-width="1.2">
      <circle cx="1108" cy="140" r="88"/>
      <circle cx="1108" cy="140" r="128"/>
      <circle cx="1108" cy="140" r="168"/>
      <circle cx="1108" cy="140" r="208"/>
    </g>
    <g transform="translate(1022 54) scale(0.168)" opacity="0.26">{ghost}</g>
  </g>
  <rect x="12" y="12" width="1256" height="256" rx="22" fill="none" stroke="{p["border"]}" stroke-width="1.2"/>

  {tile}
  <text x="180" y="102" font-family="{SERIF}" font-size="56" font-weight="700" fill="{p["ink"]}" letter-spacing="-1.2">Shrinkroll</text>
  <text x="182" y="138" font-family="{BODY}" font-size="21" font-weight="500" fill="{p["accent"]}">Local-only video &amp; photo compression. Zero tracking.</text>

  <line x1="64" y1="176" x2="910" y2="176" stroke="{p["border"]}" stroke-width="1"/>
  <text x="64" y="218" font-family="{BODY}" font-size="16" font-weight="600" fill="{p["ink"]}">$0.99 once · Data Not Collected · AGPL-3.0 source · Verified before delete</text>
</svg>
"""


def build_social_preview_svg() -> str:
    p = PALETTES["light"]
    tile = shrinkroll_tile_svg(
        112, 118, 100, "sp-tile", p["tile_fg"], p["tile_accent"], p["tile_fg"], 0.24
    )
    ghost = shrinkroll_glyph_paths(p["accent"], p["pine_bright"], p["bg_a"])
    return f"""<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 1280 640" width="1280" height="640" role="img" aria-label="Shrinkroll — Local-only video and photo compressor. $0.99 once, zero ads, zero tracking, AGPL-3.0.">
  <defs>
    <clipPath id="sp-clip">
      <rect x="64" y="64" width="1152" height="512" rx="28"/>
    </clipPath>
    <linearGradient id="sp-bg" x1="0%" y1="0%" x2="100%" y2="100%">
      <stop offset="0%" stop-color="{p["bg_a"]}"/>
      <stop offset="100%" stop-color="{p["bg_b"]}"/>
    </linearGradient>
    <linearGradient id="sp-tile" x1="0%" y1="0%" x2="100%" y2="100%">
      <stop offset="0%" stop-color="{p["tile_bg_a"]}"/>
      <stop offset="100%" stop-color="{p["tile_bg_b"]}"/>
    </linearGradient>
    <radialGradient id="sp-glow" cx="84%" cy="18%" r="52%">
      <stop offset="0%" stop-color="#1f4e68" stop-opacity="0.14"/>
      <stop offset="100%" stop-color="#1f4e68" stop-opacity="0"/>
    </radialGradient>
    <radialGradient id="sp-pine" cx="88%" cy="90%" r="48%">
      <stop offset="0%" stop-color="#205a42" stop-opacity="0.12"/>
      <stop offset="100%" stop-color="#205a42" stop-opacity="0"/>
    </radialGradient>
  </defs>
  <rect x="0" y="0" width="1280" height="640" fill="url(#sp-bg)"/>
  <rect x="0" y="0" width="1280" height="640" fill="url(#sp-glow)"/>
  <rect x="0" y="0" width="1280" height="640" fill="url(#sp-pine)"/>

  <g clip-path="url(#sp-clip)">
    <g fill="none" stroke="{p["border"]}" stroke-opacity="0.72" stroke-width="1.6">
      <circle cx="1024" cy="320" r="142"/>
      <circle cx="1024" cy="320" r="202"/>
      <circle cx="1024" cy="320" r="262"/>
    </g>
    <g transform="translate(894 190) scale(0.254)" opacity="0.24">{ghost}</g>
  </g>
  <rect x="64" y="64" width="1152" height="512" rx="28" fill="none" stroke="{p["border"]}" stroke-width="1.5"/>

  {tile}
  <text x="112" y="318" font-family="{SERIF}" font-size="92" font-weight="700" fill="{p["ink"]}" letter-spacing="-2.2">Shrinkroll</text>
  <text x="114" y="382" font-family="{BODY}" font-size="33" font-weight="500" fill="{p["accent"]}">Local-only video &amp; photo compressor.</text>
  <text x="114" y="432" font-family="{BODY}" font-size="25" fill="{p["muted"]}">$0.99 once · Zero ads · Zero tracking · AGPL-3.0</text>

  <line x1="114" y1="482" x2="848" y2="482" stroke="{p["border"]}" stroke-width="1.4"/>
  <text x="114" y="528" font-family="{SANS}" font-size="23" font-weight="600" fill="{p["pine"]}">nilnag.github.io/shrinkroll</text>
</svg>
"""


def build_universal_header_svg() -> str:
    """Full-bleed 16:9 editorial key art (5244x2950, zero text/UI/borders)."""
    glyph = shrinkroll_glyph_paths("#f6f4ef", "#2f966b", "#f6f4ef")
    rings = "\n".join(
        f'    <circle cx="2622" cy="1475" r="{r}" stroke-opacity="{op}"/>'
        for r, op in (
            (540, "0.24"),
            (720, "0.19"),
            (920, "0.15"),
            (1160, "0.12"),
            (1440, "0.09"),
            (1780, "0.07"),
            (2180, "0.05"),
        )
    )
    return f"""<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 5244 2950" width="5244" height="2950" role="img" aria-label="Shrinkroll editorial key art">
  <defs>
    <linearGradient id="uh-bg" x1="0%" y1="0%" x2="100%" y2="100%">
      <stop offset="0%" stop-color="#10151a"/>
      <stop offset="48%" stop-color="#173a4e"/>
      <stop offset="100%" stop-color="#153649"/>
    </linearGradient>
    <radialGradient id="uh-sky" cx="30%" cy="22%" r="60%">
      <stop offset="0%" stop-color="#7ab3d4" stop-opacity="0.26"/>
      <stop offset="100%" stop-color="#7ab3d4" stop-opacity="0"/>
    </radialGradient>
    <radialGradient id="uh-pine" cx="74%" cy="80%" r="58%">
      <stop offset="0%" stop-color="#2f966b" stop-opacity="0.28"/>
      <stop offset="100%" stop-color="#2f966b" stop-opacity="0"/>
    </radialGradient>
    <radialGradient id="uh-core" cx="50%" cy="50%" r="32%">
      <stop offset="0%" stop-color="#7ac4a1" stop-opacity="0.22"/>
      <stop offset="55%" stop-color="#235975" stop-opacity="0.14"/>
      <stop offset="100%" stop-color="#153649" stop-opacity="0"/>
    </radialGradient>
  </defs>
  <rect x="0" y="0" width="5244" height="2950" fill="url(#uh-bg)"/>
  <rect x="0" y="0" width="5244" height="2950" fill="url(#uh-sky)"/>
  <rect x="0" y="0" width="5244" height="2950" fill="url(#uh-pine)"/>
  <rect x="0" y="0" width="5244" height="2950" fill="url(#uh-core)"/>

  <g fill="none" stroke="#7ab3d4" stroke-width="4">
    <line x1="0" y1="1475" x2="1760" y2="1475" stroke-opacity="0.14"/>
    <line x1="3484" y1="1475" x2="5244" y2="1475" stroke-opacity="0.14"/>
    <line x1="2622" y1="0" x2="2622" y2="660" stroke-opacity="0.10"/>
    <line x1="2622" y1="2290" x2="2622" y2="2950" stroke-opacity="0.10"/>
  </g>
  <g fill="none" stroke="#a8cde0" stroke-width="3.5">
{rings}
  </g>
  <g fill="none" stroke="#7ac4a1" stroke-opacity="0.22" stroke-width="5" stroke-dasharray="18 28">
    <circle cx="2622" cy="1475" r="820"/>
    <circle cx="2622" cy="1475" r="1300"/>
  </g>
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
    radial-gradient(ellipse 85% 45% at 22% 10%, rgba(122,179,212,0.20), transparent 70%),
    radial-gradient(ellipse 75% 45% at 82% 88%, rgba(47,150,107,0.22), transparent 70%),
    linear-gradient(155deg, #132a38 0%, #1e4962 100%);
  font-family:{SANS};color:#ffffff;}}
.stage{{width:100%;height:100%;display:flex;flex-direction:column;align-items:center;
  justify-content:space-between;gap:24px;padding:{pad_top}px {pad_x}px {pad_bot}px;}}
.copy{{text-align:center;max-width:94%;margin-bottom:4px;}}
h1{{margin:0 0 {gap}px;font-size:{h_size}px;line-height:1.08;font-weight:750;
  letter-spacing:-0.025em;color:#ffffff;}}
p{{margin:0;font-family:{BODY};font-size:{s_size}px;line-height:1.35;font-weight:500;
  color:#b6d5e7;}}
.bezel{{width:{frame_w + bezel_pad * 2}px;height:{frame_h + bezel_pad * 2}px;
  padding:{bezel_pad}px;border-radius:{bezel_r}px;
  background:linear-gradient(160deg, #27323c 0%, #0d1217 48%, #1c2630 100%);
  box-shadow:0 0 0 1px rgba(255,255,255,0.24), 0 28px 64px rgba(5,12,18,0.58),
             inset 0 0 0 1px rgba(255,255,255,0.08);
  display:flex;align-items:center;justify-content:center;}}
.screen{{width:{frame_w}px;height:{frame_h}px;border-radius:{screen_r}px;overflow:hidden;
  background:#0b1015;display:flex;align-items:center;justify-content:center;}}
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
    render_svg_to_opaque_png(browser, magick, social_svg, social_out, 1280, 640, "#f1f5f7")
    og_out = site_dir / "og-image.png"
    shutil.copyfile(social_out, og_out)
    print(f"Generated {social_out.relative_to(root)} + {og_out.relative_to(root)} (1280x640)")

    uh_svg = build_universal_header_svg()
    uh_out = shots_dir / "universal-header-16x9.png"
    render_svg_to_opaque_png(browser, magick, uh_svg, uh_out, 5244, 2950, "#153649", scale=2)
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
            browser, magick, iphone_html, iphone_out, 1206, 2622, "#132a38", scale=2
        )
        web_out = web_dir / f"{idx}-{out_slug}.png"
        subprocess.run(
            [
                magick,
                str(iphone_out),
                "-background",
                "#132a38",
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
            browser, magick, ipad_html, ipad_out, 2064, 2752, "#132a38", scale=2
        )
        print(f"Framed {ipad_out.relative_to(root)} (2064x2752)")


def parse_args(argv: list[str] | None = None) -> argparse.Namespace:
    parser = argparse.ArgumentParser(
        description="Generate deterministic Shrinkroll icons, banners, key art, and framed screenshots."
    )
    parser.add_argument(
        "--frame-screenshots",
        type=Path,
        default=None,
        metavar="RAW_DIR",
        help="Directory containing raw iphone-{hero,videos,trust,triage,verified}.png and ipad-*.png captures.",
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

    if args.frame_screenshots is not None:
        frame_screenshots(browser, magick, args.frame_screenshots.resolve(), root)
    else:
        generate_brand_art(browser, magick, root)


if __name__ == "__main__":
    main(sys.argv[1:])
