from html.parser import HTMLParser
import json
from pathlib import Path
import re
import struct
import unittest
import xml.etree.ElementTree as ET
import zlib

ROOT = Path(__file__).resolve().parent.parent
SITE_DIR = ROOT / "site"
PAGES_WORKFLOW = ROOT / ".github" / "workflows" / "pages.yml"
README_PATH = ROOT / "README.md"

SCREENSHOT_SLUGS = ("01-hero", "02-largest", "03-trust", "04-triage", "05-verified")
FORBIDDEN_HTML_TAGS = frozenset({"script", "iframe", "object", "embed", "style"})
URL_ATTRS = frozenset({
    "src", "href", "srcset", "imagesrcset", "poster", "action",
    "formaction", "ping", "xlink:href", "background", "data",
})
PNG_SIGNATURE = b"\x89PNG\r\n\x1a\n"
FORBIDDEN_PNG_CHUNKS = frozenset({b"tRNS", b"tEXt", b"zTXt", b"iTXt", b"eXIf", b"tIME"})


def _normalize_url(raw: str) -> str:
    return re.sub(r"[\x00-\x1f\x7f]+", "", raw).strip().replace("\\", "/")


def _has_forbidden_css(css: str) -> list[str]:
    low = css.lower()
    hits: list[str] = []
    if "\\" in css:
        hits.append("forbidden CSS backslash escape")
    for token in ("@import", "url(", "image-set("):
        if token in low:
            hits.append(f"forbidden CSS construct '{token}'")
    return hits


class _StrictSiteHTMLParser(HTMLParser):
    def __init__(self, page_name: str) -> None:
        super().__init__(convert_charrefs=True)
        self.page_name = page_name
        self.violations: list[str] = []
        self.local_targets: list[tuple[str, str]] = []
        self.has_canonical = False
        self.has_og_image = False
        self.has_twitter_card = False
        self.has_icon = False
        self.has_apple_touch_icon = False

    def handle_starttag(self, tag: str, attrs: list[tuple[str, str | None]]) -> None:
        t = tag.lower()
        if t in FORBIDDEN_HTML_TAGS:
            self.violations.append(f"{self.page_name}: forbidden tag <{t}>")

        attr_map: dict[str, str] = {}
        for raw_k, raw_v in attrs:
            k = raw_k.lower()
            v = raw_v or ""
            attr_map.setdefault(k, v)
            if k.startswith("on"):
                self.violations.append(f"{self.page_name}: inline handler '{k}' on <{t}>")
            if k == "style":
                self.violations.append(f"{self.page_name}: inline style attribute on <{t}>")
            if t == "meta" and k == "http-equiv" and v.strip().lower() == "refresh":
                self.violations.append(f"{self.page_name}: forbidden <meta http-equiv='refresh'>")
            if k in URL_ATTRS and v:
                if k in {"srcset", "imagesrcset"}:
                    candidates = [p.strip().split()[0] for p in v.split(",") if p.strip()]
                elif k == "ping":
                    candidates = v.split()
                else:
                    candidates = [v]
                for raw_url in candidates:
                    norm = _normalize_url(raw_url)
                    low = norm.lower()
                    if not norm:
                        continue
                    if low.startswith("//") or re.match(r"^[a-z][a-z0-9+.-]*:/[^/]", low):
                        self.violations.append(
                            f"{self.page_name}: unsafe/malformed URL '{raw_url}' in <{t} {k}=...>"
                        )
                        continue
                    is_nav_link = t in {"a", "area"} and k == "href"
                    if ":" in norm.split("/", 1)[0]:
                        scheme = norm.split(":", 1)[0].lower()
                        if is_nav_link and scheme in {"https", "mailto"}:
                            if scheme == "https" and not low.startswith("https://"):
                                self.violations.append(
                                    f"{self.page_name}: malformed https URL '{raw_url}'"
                                )
                            continue
                        if not is_nav_link and low.startswith("https://nilnag.github.io/"):
                            continue
                        self.violations.append(
                            f"{self.page_name}: unsafe/external URL '{raw_url}' in <{t} {k}=...>"
                        )
                    elif k in {"href", "src"} and not norm.startswith("#"):
                        self.local_targets.append((f"<{t} {k}>", norm))

        if t == "link":
            rel_tokens = set(attr_map.get("rel", "").lower().split())
            href = attr_map.get("href", "")
            if "canonical" in rel_tokens and href.startswith("https://nilnag.github.io/shrinkroll/"):
                self.has_canonical = True
            if "icon" in rel_tokens and href == "icon.png":
                self.has_icon = True
            if "apple-touch-icon" in rel_tokens and href == "icon.png":
                self.has_apple_touch_icon = True
        elif t == "meta":
            if (
                attr_map.get("property", "").lower() == "og:image"
                and attr_map.get("content", "") == "https://nilnag.github.io/shrinkroll/og-image.png"
            ):
                self.has_og_image = True
            if (
                attr_map.get("name", "").lower() == "twitter:card"
                and attr_map.get("content", "") == "summary_large_image"
            ):
                self.has_twitter_card = True


def _parse_opaque_png_bytes(raw: bytes, label: str = "<bytes>") -> tuple[int, int, int]:
    """Validate an opaque sRGB PNG (color_type in {0, 2}, explicit sRGB/iCCP, zero metadata/tRNS)."""
    if not raw.startswith(PNG_SIGNATURE):
        raise ValueError(f"{label}: invalid PNG signature")
    pos = len(PNG_SIGNATURE)
    width = height = color_type = -1
    saw_ihdr = False
    saw_iend = False
    has_srgb_tag = False

    while pos < len(raw):
        if pos + 12 > len(raw):
            raise ValueError(f"{label}: truncated PNG chunk header")
        length, chunk_type = struct.unpack(">I4s", raw[pos : pos + 8])
        pos += 8
        if pos + length + 4 > len(raw):
            raise ValueError(f"{label}: truncated PNG chunk '{chunk_type!r}'")
        data = raw[pos : pos + length]
        pos += length
        (stored_crc,) = struct.unpack(">I", raw[pos : pos + 4])
        pos += 4
        if (zlib.crc32(chunk_type + data) & 0xFFFFFFFF) != stored_crc:
            raise ValueError(f"{label}: CRC mismatch in chunk '{chunk_type!r}'")

        if not saw_ihdr:
            if chunk_type != b"IHDR" or length != 13:
                raise ValueError(f"{label}: first chunk must be 13-byte IHDR")
            width, height, _bd, color_type, _c, _f, _i = struct.unpack(">IIBBBBB", data)
            if color_type not in {0, 2}:
                raise ValueError(
                    f"{label}: non-opaque or palette PNG color_type={color_type} (expected 0 or 2)"
                )
            saw_ihdr = True
        elif chunk_type in FORBIDDEN_PNG_CHUNKS:
            raise ValueError(f"{label}: forbidden PNG chunk '{chunk_type!r}'")
        elif chunk_type == b"sRGB":
            if length != 1 or data[0] not in (0, 1, 2, 3):
                raise ValueError(f"{label}: invalid sRGB chunk payload")
            has_srgb_tag = True
        elif chunk_type == b"iCCP":
            nul = data.find(b"\x00")
            if nul > 0 and b"srgb" in data[:nul].lower():
                has_srgb_tag = True
        elif chunk_type == b"IEND":
            saw_iend = True
            break

    if not saw_ihdr or not saw_iend:
        raise ValueError(f"{label}: missing IHDR or IEND chunk")
    if not has_srgb_tag:
        raise ValueError(f"{label}: missing explicit sRGB color-space declaration")
    return width, height, color_type


def _make_synthetic_png(
    width: int,
    height: int,
    color_type: int,
    extra_chunks: tuple[tuple[bytes, bytes], ...] = (),
    include_srgb: bool = True,
) -> bytes:
    def chunk(ctype: bytes, data: bytes) -> bytes:
        crc = zlib.crc32(ctype + data) & 0xFFFFFFFF
        return struct.pack(">I4s", len(data), ctype) + data + struct.pack(">I", crc)

    ihdr = struct.pack(">IIBBBBB", width, height, 8, color_type, 0, 0, 0)
    parts = [PNG_SIGNATURE, chunk(b"IHDR", ihdr)]
    if include_srgb:
        parts.append(chunk(b"sRGB", b"\x00"))
    for ctype, data in extra_chunks:
        parts.append(chunk(ctype, data))
    parts.append(chunk(b"IDAT", zlib.compress(b"\x00" * (width * 4 + 1))))
    parts.append(chunk(b"IEND", b""))
    return b"".join(parts)


class ReleaseAssetsTests(unittest.TestCase):
    def test_site_html_css_rules_and_scanner_bypass_vectors(self) -> None:
        html_files = sorted(SITE_DIR.glob("*.html"))
        self.assertEqual(
            {p.name for p in html_files},
            {"index.html", "press.html", "privacy.html", "support.html"},
        )
        violations: list[str] = []
        for path in html_files:
            parser = _StrictSiteHTMLParser(path.name)
            parser.feed(path.read_text(encoding="utf-8"))
            violations.extend(parser.violations)
            for flag, label in (
                (parser.has_canonical, 'rel="canonical"'),
                (parser.has_og_image, 'property="og:image"'),
                (parser.has_twitter_card, 'name="twitter:card"'),
                (parser.has_icon, 'rel="icon" href="icon.png"'),
                (parser.has_apple_touch_icon, 'rel="apple-touch-icon" href="icon.png"'),
            ):
                if not flag:
                    violations.append(f"{path.name}: missing required head tag {label}")

        css = (SITE_DIR / "styles.css").read_text(encoding="utf-8")
        violations.extend(_has_forbidden_css(css))
        self.assertEqual(violations, [], "\n".join(violations))

        bad_html = (
            '<p style="color:red">x</p>',
            '<img src="https://evil.example/x" src="icon.png">',
            '<script>alert(1)</script>',
            '<iframe src="https://evil.example"></iframe>',
            '<meta http-equiv="refresh" content="0;url=https://evil.example">',
            '<a href="java&#9;script:alert(1)">x</a>',
            '<a href="//evil.example/x">x</a>',
            '<a href="\\\\evil.example/x">x</a>',
            '<button onclick="x()">go</button>',
        )
        for snip in bad_html:
            probe = _StrictSiteHTMLParser("probe.html")
            probe.feed(snip)
            self.assertTrue(probe.violations, f"HTML scanner failed to catch: {snip}")
        self.assertTrue(_has_forbidden_css('@import "x.css";'))
        self.assertTrue(_has_forbidden_css("body { background: url(a.png); }"))
        self.assertTrue(_has_forbidden_css('body { background: image-set("a.png" 1x); }'))
        self.assertTrue(_has_forbidden_css(r"body { background: u\72l(a.png); }"))

    def test_site_html_and_css_hygiene(self) -> None:
        html_files = sorted(SITE_DIR.glob("*.html"))
        self.assertGreaterEqual(len(html_files), 4)
        violations: list[str] = []
        site_root = SITE_DIR.resolve()
        for path in html_files:
            parser = _StrictSiteHTMLParser(path.name)
            parser.feed(path.read_text(encoding="utf-8"))
            violations.extend(parser.violations)
            for ctx, target in parser.local_targets:
                clean = target.split("#", 1)[0].split("?", 1)[0]
                if not clean:
                    continue
                resolved = (SITE_DIR / clean).resolve()
                if not resolved.is_relative_to(site_root) or not resolved.is_file():
                    violations.append(f"{path.name}: unresolved local target '{target}' in {ctx}")
        css = (SITE_DIR / "styles.css").read_text(encoding="utf-8")
        violations.extend(_has_forbidden_css(css))
        self.assertEqual(violations, [], "\n".join(violations))

    def test_pages_workflow_deploys_site(self) -> None:
        self.assertTrue(PAGES_WORKFLOW.is_file(), "Missing .github/workflows/pages.yml")
        wf = PAGES_WORKFLOW.read_text(encoding="utf-8")
        for needle in (
            "permissions: {}",
            "contents: read",
            "pages: write",
            "id-token: write",
            "cancel-in-progress: false",
            "mode: static",
        ):
            self.assertIn(needle, wf, f"pages.yml missing '{needle}'")
        self.assertRegex(
            wf,
            r"uses:\s*nilnag/\.github/\.github/workflows/pages-deploy\.yml@[0-9a-f]{40}\b",
            "pages.yml must call SHA-pinned reusable nilnag pages-deploy.yml",
        )

    def test_svg_banners_and_licenses(self) -> None:
        violations: list[str] = []
        banner_rel_paths = ("docs/art/repo-banner-light.svg", "docs/art/repo-banner-dark.svg")
        for rel in banner_rel_paths:
            svg_path = ROOT / rel
            if not svg_path.is_file():
                violations.append(f"Missing SVG banner: {rel}")
                continue
            svg_text = svg_path.read_text(encoding="utf-8")
            stripped_ns = re.sub(r'xmlns\s*=\s*["\']http://www\.w3\.org/2000/svg["\']', "", svg_text)
            low = stripped_ns.lower()
            for tok in ("<script", "@import", "http://", "https://", "<image", "<foreignobject", "data:"):
                if tok in low:
                    violations.append(f"{rel}: forbidden CSP token '{tok}'")
            if re.search(r"\bon[a-z]+\s*=", low):
                violations.append(f"{rel}: forbidden inline event handler")
            try:
                root_el = ET.fromstring(svg_text)
                if root_el.attrib.get("role") != "img":
                    violations.append(f"{rel}: missing role='img'")
                if not (root_el.attrib.get("aria-label") or "").strip():
                    violations.append(f"{rel}: missing non-empty aria-label")
                if root_el.attrib.get("viewBox") != "0 0 1280 280":
                    violations.append(f"{rel}: viewBox must be '0 0 1280 280'")
            except ET.ParseError as exc:
                violations.append(f"{rel}: invalid XML ({exc})")

        readme = README_PATH.read_text(encoding="utf-8")
        pic_blocks = re.findall(r"<picture\b[^>]*>.*?</picture>", readme, flags=re.IGNORECASE | re.DOTALL)
        if not any(all(rel in blk for rel in banner_rel_paths) for blk in pic_blocks):
            violations.append("README.md: missing <picture> block referencing both repo-banner-light/dark.svg")

        license_paths = (
            ROOT / "Assets.xcassets" / "AppIcon.appiconset" / "LICENSE",
            ROOT / "docs" / "art" / "LICENSE",
            ROOT / "docs" / "screenshots" / "LICENSE",
            ROOT / "site" / "LICENSE",
        )
        ref_bytes = (ROOT / "site" / "LICENSE").read_bytes()
        if b"Attribution-NonCommercial-NoDerivatives 4.0" not in ref_bytes:
            violations.append("site/LICENSE is not CC BY-NC-ND 4.0")
        for lic_path in license_paths:
            if not lic_path.is_file():
                violations.append(f"Missing CC BY-NC-ND 4.0 LICENSE: {lic_path.relative_to(ROOT).as_posix()}")
            elif lic_path.read_bytes() != ref_bytes:
                violations.append(f"LICENSE byte mismatch vs site/LICENSE: {lic_path.relative_to(ROOT).as_posix()}")

        if (
            not PAGES_WORKFLOW.is_file()
            or "nilnag/.github/.github/workflows/pages-deploy.yml@" not in PAGES_WORKFLOW.read_text(encoding="utf-8")
            or "mode: static" not in PAGES_WORKFLOW.read_text(encoding="utf-8")
        ):
            violations.append(".github/workflows/pages.yml missing or does not call reusable workflow with 'mode: static'")

        self.assertEqual(violations, [], "\n".join(violations))

    def test_png_parser_enforces_opacity_srgb_and_clean_metadata(self) -> None:
        self.assertEqual(_parse_opaque_png_bytes(_make_synthetic_png(16, 16, 2), "rgb_srgb"), (16, 16, 2))
        self.assertEqual(_parse_opaque_png_bytes(_make_synthetic_png(16, 16, 0), "gray_srgb"), (16, 16, 0))
        for bad_label, bad_bytes in (
            ("untagged_rgb", _make_synthetic_png(16, 16, 2, include_srgb=False)),
            ("rgba", _make_synthetic_png(16, 16, 6)),
            ("gray_alpha", _make_synthetic_png(16, 16, 4)),
            ("palette", _make_synthetic_png(16, 16, 3)),
            ("rgb_trns", _make_synthetic_png(16, 16, 2, extra_chunks=((b"tRNS", b"\x00\x00\x00\x00\x00\x00"),))),
            ("rgb_text", _make_synthetic_png(16, 16, 2, extra_chunks=((b"tEXt", b"Author\x00test"),))),
            ("rgb_bad_srgb", _make_synthetic_png(16, 16, 2, extra_chunks=((b"sRGB", b"\x09"),), include_srgb=False)),
        ):
            with self.assertRaises(ValueError, msg=f"PNG parser should reject {bad_label}"):
                _parse_opaque_png_bytes(bad_bytes, bad_label)

    def test_png_dimensions_and_opaque_srgb(self) -> None:
        expected_pngs: list[tuple[str, tuple[int, int]]] = [
            ("Assets.xcassets/AppIcon.appiconset/icon-light-1024.png", (1024, 1024)),
            ("Assets.xcassets/AppIcon.appiconset/icon-dark-1024.png", (1024, 1024)),
            ("Assets.xcassets/AppIcon.appiconset/icon-tinted-1024.png", (1024, 1024)),
            ("docs/art/social-preview-shrinkroll.png", (1280, 640)),
            ("site/og-image.png", (1280, 640)),
            ("site/icon.png", (512, 512)),
            ("docs/screenshots/universal-header-16x9.png", (5244, 2950)),
        ]
        for slug in SCREENSHOT_SLUGS:
            expected_pngs.append((f"docs/screenshots/iphone-medium-{slug}.png", (1206, 2622)))
            expected_pngs.append((f"docs/screenshots/ipad-13-{slug}.png", (2064, 2752)))
            expected_pngs.append((f"site/screenshots/{slug}.png", (603, 1311)))

        violations: list[str] = []
        for rel, (exp_w, exp_h) in expected_pngs:
            png_path = ROOT / rel
            if not png_path.is_file():
                violations.append(f"Missing PNG: {rel}")
                continue
            try:
                w, h, _ct = _parse_opaque_png_bytes(png_path.read_bytes(), rel)
                if (w, h) != (exp_w, exp_h):
                    violations.append(f"{rel}: expected {exp_w}x{exp_h}, got {w}x{h}")
            except ValueError as exc:
                violations.append(str(exc))

        contents_path = ROOT / "Assets.xcassets" / "AppIcon.appiconset" / "Contents.json"
        if not contents_path.is_file():
            violations.append("Missing Assets.xcassets/AppIcon.appiconset/Contents.json")
        else:
            contents = json.loads(contents_path.read_text(encoding="utf-8"))
            referenced = {
                img.get("filename")
                for img in contents.get("images", [])
                if isinstance(img, dict) and img.get("filename")
            }
            for fn in ("icon-light-1024.png", "icon-dark-1024.png", "icon-tinted-1024.png"):
                if fn not in referenced:
                    violations.append(f"Contents.json does not reference {fn}")

        self.assertEqual(violations, [], "\n".join(violations))


if __name__ == "__main__":
    unittest.main()
