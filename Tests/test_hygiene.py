from html.parser import HTMLParser
import json
from pathlib import Path
import plistlib
import re
import struct
import unittest
import xml.etree.ElementTree as ET
import zlib

ROOT = Path(__file__).resolve().parent.parent
SOURCES_DIR = ROOT / "Sources"
SHRINKROLL_CORE_DIR = SOURCES_DIR / "ShrinkrollCore"
PRIVACY_MANIFEST = ROOT / "PrivacyInfo.xcprivacy"
APP_STORE_DOC = ROOT / "docs" / "APP-STORE.md"
SITE_DIR = ROOT / "site"
PAGES_WORKFLOW = ROOT / ".github" / "workflows" / "pages.yml"
README_PATH = ROOT / "README.md"

FORBIDDEN_SWIFT_PATTERNS = (
    (r"\bvalue\s*\(\s*forKey", "value(forKey"),
    (r"@\s*unchecked\s+Sendable\b", "@unchecked Sendable"),
    (r"\bnonisolated\s*\(\s*unsafe\s*\)", "nonisolated(unsafe)"),
    (r"\bSubscriptionStoreView\b", "SubscriptionStoreView"),
    (r"\bStoreView\b", "StoreView"),
    (r"\bPurchaseResult\b", "PurchaseResult"),
    (r"\bProduct\s*\.\s*products\b", "Product.products"),
    (r"\bTransaction\s*\.\s*currentEntitlements\b", "Transaction.currentEntitlements"),
    (r"\bSKStoreReviewController\b", "SKStoreReviewController"),
)

ADDITIONAL_IAP_PATTERNS = (
    (r"\bTransaction\s*\.\s*updates\b", "Transaction.updates"),
    (r"\bProduct\s*\.\s*SubscriptionInfo\b", "Product.SubscriptionInfo"),
    (r"\bAppStore\s*\.\s*showManageSubscriptions\b", "AppStore.showManageSubscriptions"),
    (r"\bAppStore\s*\.\s*sync\b", "AppStore.sync"),
    (r"\.\s*purchase\s*\(", ".purchase("),
    (r"\bSKPayment\b", "SKPayment"),
    (r"\bSKProductsRequest\b", "SKProductsRequest"),
)

STOREKIT_IMPORT_PATTERN = re.compile(r"(?<![.`\w])import\s+StoreKit\b")
ALLOWED_STOREKIT_REVIEW_PATTERN = re.compile(
    r"\bAppStore\s*\.\s*requestReview\s*\(\s*in\s*:"
)
SWIFT_IMPORT_PATTERN = re.compile(
    r"(?<![.`\w])import\s+(?:(?:typealias|struct|class|enum|protocol|let|var|func)\s+)?"
    r"(`?[A-Za-z_][A-Za-z0-9_]*`?(?:\s*\.\s*`?[A-Za-z_][A-Za-z0-9_]*`?)*)"
)
ALLOWED_CORE_IMPORTS = frozenset({"Foundation"})

TRADEMARK_BLOCKLIST = (
    "fuelly", "discord", "proraw", "prores", "carfax", "drivvo", "swipewipe",
    "cleanerguru", "cleaner guru", "clever cleaner", "cleanup", "lubelogger",
    "road trip", "simply auto", "keepauto", "wrenchtime", "slidebox", "sponge",
    "shrink vids", "kompresso", "selects", "kompakt", "iphone", "ipad", "icloud",
    "whatsapp", "instagram", "tiktok",
)

REQUIRED_API_REASONS = {
    "NSPrivacyAccessedAPICategoryUserDefaults": "CA92.1",
    "NSPrivacyAccessedAPICategoryFileTimestamp": "C617.1",
    "NSPrivacyAccessedAPICategoryDiskSpace": "E174.1",
}

EXPECTED_TITLE = "Shrinkroll: Video Compressor"
EXPECTED_SUBTITLE = "Open Source. Local Only."
EXPECTED_PROMO = (
    "Shrink large 4K videos and clear old screenshots right on your device. "
    "Open-source, offline by default, and checks every saved copy before moving originals."
)
EXPECTED_LOCALE_KEYWORDS = (
    ("en-US", "photo cleaner,free up space,reduce file size,duplicate,offline,storage,burst,screenshot,hevc,shrink", 99),
    ("es-MX", "compress video,mp4,mov,uhd,email,chat,resize,camera roll,swipe,privacy,batch,cleaner,raw,megabyte", 97),
    ("en-GB", "video shrinker,photo compressor,clean storage,duplicate photos,batch compress,offline,private,heic", 98),
)

SCREENSHOT_SLUGS = ("01-hero", "02-largest", "03-trust", "04-triage", "05-verified")

FORBIDDEN_HTML_TAGS = frozenset({"script", "iframe", "object", "embed", "style"})
URL_ATTRS = frozenset({
    "src", "href", "srcset", "imagesrcset", "poster", "action",
    "formaction", "ping", "xlink:href", "background", "data",
})
PNG_SIGNATURE = b"\x89PNG\r\n\x1a\n"


def _strip_swift_comments_and_strings(source: str) -> str:
    """Strip Swift // line comments, nested /* */ block comments, and string literals.

    Comments and literal text are replaced with whitespace (preserving newlines).
    Code inside string interpolations (\\(...) and \\#(...)) is preserved for scanning.
    """
    out: list[str] = []
    stack: list[tuple[str, int, bool]] = [("code", 0, False)]
    i = 0
    n = len(source)

    while i < n:
        mode, count, flag = stack[-1]

        if mode == "code":
            if source.startswith("//", i):
                out.append(" ")
                i += 2
                while i < n and source[i] not in ("\n", "\r"):
                    i += 1
                continue

            if source.startswith("/*", i):
                out.append(" ")
                i += 2
                depth = 1
                while i < n and depth > 0:
                    if source.startswith("/*", i):
                        depth += 1
                        i += 2
                    elif source.startswith("*/", i):
                        depth -= 1
                        i += 2
                    else:
                        if source[i] == "\n":
                            out.append("\n")
                        i += 1
                continue

            ch = source[i]
            if ch == "#" or ch == '"':
                hashes = 0
                j = i
                while j < n and source[j] == "#":
                    hashes += 1
                    j += 1
                if j < n and source[j] == '"':
                    if source.startswith('"""', j):
                        stack.append(("string", hashes, True))
                        i = j + 3
                    else:
                        stack.append(("string", hashes, False))
                        i = j + 1
                    out.append(" ")
                    continue
                if ch == "#":
                    out.append(source[i:j])
                    i = j
                    continue

            if ch == "(" and flag:
                stack[-1] = ("code", count + 1, True)
                out.append("(")
                i += 1
                continue

            if ch == ")" and flag:
                if count == 0:
                    stack.pop()
                    out.append(" ")
                else:
                    stack[-1] = ("code", count - 1, True)
                    out.append(")")
                i += 1
                continue

            out.append(ch)
            i += 1
        else:
            hashes = count
            is_multiline = flag
            close_delim = ('"""' if is_multiline else '"') + ("#" * hashes)
            escape_prefix = "\\" + ("#" * hashes)

            if source.startswith(close_delim, i):
                stack.pop()
                out.append(" ")
                i += len(close_delim)
                continue

            if source.startswith(escape_prefix, i):
                after_escape = i + len(escape_prefix)
                if after_escape < n and source[after_escape] == "(":
                    stack.append(("code", 0, True))
                    out.append(" ")
                    i = after_escape + 1
                    continue
                if after_escape < n:
                    if source[after_escape] == "\n":
                        out.append("\n")
                    i = after_escape + 1
                    continue
                i = after_escape
                continue

            ch = source[i]
            if ch == "\n":
                out.append("\n")
                if not is_multiline:
                    stack.pop()
            i += 1

    return "".join(out)


def _scan_core_imports(path_label: str, source: str) -> list[str]:
    code = _strip_swift_comments_and_strings(source)
    violations: list[str] = []
    for match in SWIFT_IMPORT_PATTERN.finditer(code):
        module = re.sub(r"\s+", "", match.group(1)).replace("`", "")
        if module not in ALLOWED_CORE_IMPORTS:
            violations.append(
                f"{path_label}: ShrinkrollCore may only import Foundation, found 'import {module}'"
            )
    return violations


def _scan_swift_source(path_label: str, source: str) -> list[str]:
    violations: list[str] = []
    code = _strip_swift_comments_and_strings(source)

    for pattern, label in FORBIDDEN_SWIFT_PATTERNS:
        if re.search(pattern, code):
            violations.append(f"{path_label}: forbidden token '{label}'")

    if STOREKIT_IMPORT_PATTERN.search(code):
        if not ALLOWED_STOREKIT_REVIEW_PATTERN.search(code):
            violations.append(
                f"{path_label}: 'import StoreKit' is only permitted for AppStore.requestReview(in:)"
            )
        for pattern, label in ADDITIONAL_IAP_PATTERNS:
            if re.search(pattern, code):
                violations.append(
                    f"{path_label}: forbidden StoreKit purchase/IAP call '{label}'"
                )

    return violations


def _check_trademarks(text: str, context: str) -> list[str]:
    violations: list[str] = []
    low = text.lower()
    for term in TRADEMARK_BLOCKLIST:
        if re.search(rf"(?<![a-z]){re.escape(term)}(?![a-z])", low):
            violations.append(f"Blocked trademark/competitor '{term}' in {context}: {text}")
    return violations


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
    """Validate an opaque PNG (color_type in {0, 2}, zero tRNS chunks) and return (w, h, color_type)."""
    if not raw.startswith(PNG_SIGNATURE):
        raise ValueError(f"{label}: invalid PNG signature")
    pos = len(PNG_SIGNATURE)
    width = height = color_type = -1
    saw_ihdr = False
    saw_iend = False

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
        elif chunk_type == b"tRNS":
            raise ValueError(f"{label}: forbidden tRNS transparency chunk")
        elif chunk_type == b"IEND":
            saw_iend = True
            break

    if not saw_ihdr or not saw_iend:
        raise ValueError(f"{label}: missing IHDR or IEND chunk")
    return width, height, color_type


def _make_synthetic_png(
    width: int, height: int, color_type: int, extra_chunks: tuple[tuple[bytes, bytes], ...] = ()
) -> bytes:
    def chunk(ctype: bytes, data: bytes) -> bytes:
        crc = zlib.crc32(ctype + data) & 0xFFFFFFFF
        return struct.pack(">I4s", len(data), ctype) + data + struct.pack(">I", crc)

    ihdr = struct.pack(">IIBBBBB", width, height, 8, color_type, 0, 0, 0)
    parts = [PNG_SIGNATURE, chunk(b"IHDR", ihdr)]
    for ctype, data in extra_chunks:
        parts.append(chunk(ctype, data))
    parts.append(chunk(b"IDAT", zlib.compress(b"\x00" * (width * 4 + 1))))
    parts.append(chunk(b"IEND", b""))
    return b"".join(parts)


class HygieneTests(unittest.TestCase):
    def test_swift_sources_have_no_forbidden_tokens_or_iap_calls(self) -> None:
        swift_files = sorted(SOURCES_DIR.rglob("*.swift"))
        self.assertGreater(len(swift_files), 0, "Expected Swift source files under Sources/")

        violations: list[str] = []
        for path in swift_files:
            rel = path.relative_to(ROOT).as_posix()
            violations.extend(_scan_swift_source(rel, path.read_text(encoding="utf-8")))

        self.assertEqual(violations, [], "\n".join(violations))

    def test_shrinkroll_core_imports_only_foundation(self) -> None:
        core_files = sorted(SHRINKROLL_CORE_DIR.rglob("*.swift"))
        self.assertGreater(
            len(core_files), 0, "Expected Swift source files under Sources/ShrinkrollCore/"
        )

        violations: list[str] = []
        for path in core_files:
            rel = path.relative_to(ROOT).as_posix()
            violations.extend(_scan_core_imports(rel, path.read_text(encoding="utf-8")))

        self.assertEqual(violations, [], "\n".join(violations))

    def test_core_import_scanner_edge_cases(self) -> None:
        bad_samples = [
            "import UIKit",
            "import Foundation\nimport SwiftUI",
            "import Foundation; import Photos",
            "import\n  AVFoundation",
            "import /* sneaky */ CoreGraphics",
            "@_exported import Combine",
            "import class UIKit.UIView",
            "import Foundation.NSData",
            "import `UIKit`",
            "@testable import ShrinkrollCore",
            "/* outer /* inner */ */ import Darwin",
        ]
        for sample in bad_samples:
            self.assertTrue(_scan_core_imports("CoreProbe.swift", sample), f"Failed to flag: {sample!r}")

        safe_samples = [
            "import Foundation\nlet ok = true\n",
            "public import Foundation\n",
            "// import UIKit\nimport Foundation\n",
            "/* outer /* import Photos */ import SwiftUI */\nimport Foundation\n",
            'import Foundation\nlet msg = "import UIKit"\n',
            'import Foundation\nlet raw = #"import AVFoundation"#\n',
            'import Foundation\nlet block = """\nimport CoreMedia\n"""\n',
            "import Foundation\nlet x = loader.import\n",
            "/// Doc café 📸: never import UIKit\nimport Foundation\n",
        ]
        for sample in safe_samples:
            self.assertEqual(
                _scan_core_imports("CoreSafe.swift", sample),
                [],
                f"Unexpected violation for: {sample!r}",
            )

    def test_swift_scanner_catches_forbidden_tokens_and_allows_review_only_storekit(self) -> None:
        bad_samples = [
            'asset.value(forKey: "fileSize")',
            'asset.value(\n    forKey: "fileSize"\n)',
            'asset.value/* c */(/* c */forKey: "fileSize")',
            'let s = "\\(asset.value(forKey: "fileSize"))"',
            'let s = #"\\#(asset.value(forKey: "fileSize"))"#',
            "final class Foo: @unchecked Sendable {}",
            "final class Foo: @unchecked\n  Sendable {}",
            "final class Foo: @ unchecked Sendable {}",
            "nonisolated(unsafe) var cache = 0",
            "nonisolated ( unsafe ) var cache = 0",
            "nonisolated(\n    unsafe\n) var cache = 0",
            "nonisolated/* comment */(unsafe) var cache = 0",
            'SubscriptionStoreView(groupID: "x")',
            "StoreView(ids: [])",
            "let r: PurchaseResult = .pending",
            'let products = try await Product.products(for: ["id"])',
            'let products = try await Product\n  .\n  products(for: ["id"])',
            "for await tx in Transaction.currentEntitlements { _ = tx }",
            "for await tx in Transaction\n  .currentEntitlements { _ = tx }",
            "SKStoreReviewController.requestReview()",
            "import StoreKit\nfunc buy() { _ = AppStore.sync }",
            "import StoreKit\nfunc buy() { _ = AppStore\n  .\n  sync }",
            "import StoreKit\nfunc manage(s: UIWindowScene) { AppStore\n  .showManageSubscriptions(in: s) }",
            "import StoreKit\nfunc updates() { _ = Transaction\n  .updates }",
            "import StoreKit\nfunc buy() { try? p\n  .purchase() }",
            "import\nStoreKit\nlet x = 1",
            'import StoreKit\nlet fake = "AppStore.requestReview(in:"',
            "import StoreKit\n// AppStore.requestReview(in: scene)\nlet x = 1",
            '/* // */ asset.value(forKey: "fileSize")',
            "/* outer /* inner */ end */ nonisolated(unsafe) var x = 1",
            '/// café 📸\nasset.value(\n    forKey: "café"\n)',
        ]
        for sample in bad_samples:
            self.assertTrue(_scan_swift_source("probe.swift", sample), f"Failed to flag: {sample!r}")

        allowed_review = (
            "import StoreKit\n"
            "func prompt(scene: UIWindowScene) { AppStore.requestReview(in: scene) }\n"
        )
        self.assertEqual(_scan_swift_source("Review.swift", allowed_review), [])

        allowed_multiline_review = (
            "import StoreKit\n"
            "func prompt(scene: UIWindowScene) {\n"
            "  AppStore\n"
            "    .requestReview(\n"
            "      in: scene\n"
            "    )\n"
            "}\n"
        )
        self.assertEqual(_scan_swift_source("Review.swift", allowed_multiline_review), [])

        safe_samples = [
            "// Never call value(forKey:) or use @unchecked Sendable or nonisolated(unsafe).\nlet ok = true\n",
            '/// Doc with Unicode café 📸 — never use SKStoreReviewController.\nlet ok = true\n',
            '/* outer /* nested */ still comment value(forKey: "x") nonisolated(unsafe) */\nlet ok = true\n',
            '/* unicode 日本語 /* nested café 📸 */ @unchecked Sendable */\nlet ok = true\n',
            '// comment with "unclosed quote\nlet ok = true\n',
            'let msg = "Never call value(forKey:) or nonisolated(unsafe) or SKStoreReviewController"\n',
            'let url = "https://example.com" // trailing\nlet ok = true\n',
            'let raw = #"/* not a comment */ value(forKey: "x") nonisolated(unsafe)"#\nlet ok = true\n',
            'let raw2 = ##"nested "# quote value(forKey: "x")"##\nlet ok = true\n',
            'let doc = """\n  Prose mentioning value(forKey:), @unchecked Sendable,\n  and SKStoreReviewController — café 📸\n  """\nlet ok = true\n',
            'let escaped = "quote \\" value(forKey: \\"k\\") \\\\"\nlet ok = true\n',
            'let escInterp = "literal \\\\(value(forKey: \\"k\\"))"\nlet ok = true\n',
            "let benign = #available(iOS 17, *)\nlet ok = true\n",
        ]
        for sample in safe_samples:
            self.assertEqual(
                _scan_swift_source("Safe.swift", sample),
                [],
                f"Unexpected violation for: {sample!r}",
            )

    def test_storekit_review_with_app_transaction_and_every_forbidden_token_individually(self) -> None:
        allowed_prod_review = (
            "import StoreKit\n"
            "func prompt(scene: UIWindowScene) async {\n"
            "  if let tx = try? await AppTransaction.shared, case let .verified(v) = tx, v.environment == .production {\n"
            "    AppStore.requestReview(in: scene)\n"
            "  }\n"
            "}\n"
        )
        self.assertEqual(_scan_swift_source("ReviewProd.swift", allowed_prod_review), [])

        forbidden_swift_probes = {
            "value(forKey": 'let x = obj.value(forKey: "fileSize")',
            "@unchecked Sendable": "final class Box: @unchecked Sendable {}",
            "nonisolated(unsafe)": "nonisolated(unsafe) var globalFlag = false",
            "SubscriptionStoreView": 'let v = SubscriptionStoreView(groupID: "g")',
            "StoreView": "let v = StoreView(ids: [])",
            "PurchaseResult": "func f(_ r: PurchaseResult) {}",
            "Product.products": 'let p = try await Product.products(for: ["a"])',
            "Transaction.currentEntitlements": "for await t in Transaction.currentEntitlements { _ = t }",
            "SKStoreReviewController": "SKStoreReviewController.requestReview()",
        }
        self.assertEqual(set(forbidden_swift_probes), {lbl for _, lbl in FORBIDDEN_SWIFT_PATTERNS})
        for label, snippet in forbidden_swift_probes.items():
            hits = _scan_swift_source("SingleForbidden.swift", snippet)
            self.assertTrue(
                any(label in h for h in hits),
                f"Expected violation naming '{label}' for {snippet!r}, got {hits}",
            )

        iap_probes = {
            "Transaction.updates": "for await u in Transaction.updates { _ = u }",
            "Product.SubscriptionInfo": "var info: Product.SubscriptionInfo? = nil",
            "AppStore.showManageSubscriptions": "try await AppStore.showManageSubscriptions(in: scene)",
            "AppStore.sync": "try await AppStore.sync()",
            ".purchase(": "let _ = try await item.purchase()",
            "SKPayment": "let p = SKPayment()",
            "SKProductsRequest": "let req = SKProductsRequest(productIdentifiers: [])",
        }
        self.assertEqual(set(iap_probes), {lbl for _, lbl in ADDITIONAL_IAP_PATTERNS})
        for label, snippet in iap_probes.items():
            src = (
                "import StoreKit\n"
                "func f(scene: UIWindowScene) async throws {\n"
                "  AppStore.requestReview(in: scene)\n"
                f"  {snippet}\n"
                "}\n"
            )
            hits = _scan_swift_source("SingleIAP.swift", src)
            self.assertTrue(
                any(label in h for h in hits),
                f"Expected IAP violation naming '{label}' for {snippet!r}, got {hits}",
            )

    def test_strip_swift_comments_and_strings_edge_cases(self) -> None:
        self.assertEqual(_strip_swift_comments_and_strings("a/* b /* c */ d */e").strip(), "a e")
        self.assertNotIn("secret", _strip_swift_comments_and_strings('let s = "secret café 📸"'))
        self.assertIn("kept", _strip_swift_comments_and_strings('let s = "hidden \\(kept) hidden"'))
        self.assertNotIn("ignored", _strip_swift_comments_and_strings('let s = "ignored \\\\(also_ignored)"'))
        self.assertNotIn("raw", _strip_swift_comments_and_strings('let s = ##"raw "# /* not comment */"##'))
        self.assertNotIn("comment", _strip_swift_comments_and_strings('let s = ##"raw "# /* not comment */"##'))
        self.assertIn("rawExpr", _strip_swift_comments_and_strings('let s = #"raw \\#(rawExpr) end"#'))
        self.assertIn("deepExpr", _strip_swift_comments_and_strings('let s = "outer \\("inner \\(deepExpr)")"'))
        self.assertNotIn(
            "embedded",
            _strip_swift_comments_and_strings(
                'let s = """\n"a"\n""b""\n\\"\\"\\"\nembedded value(forKey: "k")\n"""'
            ),
        )
        self.assertNotIn(
            "secret",
            _strip_swift_comments_and_strings('let s = #"""\nsecret """ still inside\n"""#'),
        )
        self.assertNotIn("unclosed", _strip_swift_comments_and_strings("let a = 1 /* unclosed comment"))
        self.assertEqual(_strip_swift_comments_and_strings("let a = 1 /*/").strip(), "let a = 1")
        self.assertEqual(
            _strip_swift_comments_and_strings("let a = 1 // café 日本語\nlet b = 2"),
            "let a = 1  \nlet b = 2",
        )

    def test_privacy_manifest_matches_data_not_collected_and_required_reasons(self) -> None:
        self.assertTrue(PRIVACY_MANIFEST.is_file(), "Missing PrivacyInfo.xcprivacy")
        with PRIVACY_MANIFEST.open("rb") as fh:
            manifest = plistlib.load(fh)

        self.assertIs(manifest.get("NSPrivacyTracking"), False)
        self.assertEqual(manifest.get("NSPrivacyTrackingDomains"), [])
        self.assertEqual(manifest.get("NSPrivacyCollectedDataTypes"), [])

        api_entries = manifest.get("NSPrivacyAccessedAPITypes")
        self.assertIsInstance(api_entries, list)

        reasons_by_category: dict[str, set[str]] = {}
        for entry in api_entries:
            category = entry.get("NSPrivacyAccessedAPIType")
            reasons = entry.get("NSPrivacyAccessedAPITypeReasons", [])
            if isinstance(category, str) and isinstance(reasons, list):
                reasons_by_category.setdefault(category, set()).update(reasons)

        for category, expected_reason in REQUIRED_API_REASONS.items():
            self.assertIn(category, reasons_by_category, f"Missing API category {category}")
            self.assertIn(
                expected_reason,
                reasons_by_category[category],
                f"Missing reason {expected_reason} for {category}",
            )

    def test_app_store_metadata_hygiene(self) -> None:
        self.assertTrue(APP_STORE_DOC.is_file(), "Missing docs/APP-STORE.md")
        text = APP_STORE_DOC.read_text(encoding="utf-8")
        violations: list[str] = []

        field_specs = (
            ("Title", r"^-\s*\*\*Title\s*\([^)]*\):\*\*\s*`([^`]+)`\s*\((\d+)\s*chars?\)", EXPECTED_TITLE, 30),
            ("Subtitle", r"^-\s*\*\*Subtitle\s*\([^)]*\):\*\*\s*`([^`]+)`\s*\((\d+)\s*chars?\)", EXPECTED_SUBTITLE, 30),
            ("Promotional Text", r"^-\s*\*\*Promotional Text\s*\([^)]*\):\*\*\s*`([^`]+)`\s*\((\d+)\s*chars?\)", EXPECTED_PROMO, 170),
        )
        for label, pattern, expected, max_chars in field_specs:
            match = re.search(pattern, text, flags=re.MULTILINE)
            if not match:
                violations.append(f"Missing {label} line with char count in docs/APP-STORE.md")
                continue
            val, stated_chars = match.group(1), int(match.group(2))
            if val != expected:
                violations.append(f"{label} mismatch: got {val!r}, expected {expected!r}")
            if len(val) != stated_chars:
                violations.append(f"{label} stated ({stated_chars} chars) != actual {len(val)}")
            if len(val) > max_chars:
                violations.append(f"{label} exceeds {max_chars} chars ({len(val)})")
            if "$" in val:
                violations.append(f"Price '$' found in {label}: {val}")
            violations.extend(_check_trademarks(val, label))

        kw_rows = re.findall(
            r"^\|\s*`(en-US|es-MX|en-GB)`[^|]*\|\s*`([^`]+)`\s*\|\s*(\d+)\s*bytes\s*\|",
            text,
            flags=re.MULTILINE,
        )
        self.assertEqual(len(kw_rows), 3, f"Expected 3 locale keyword rows in docs/APP-STORE.md, found {len(kw_rows)}")
        by_locale = {loc: (kw, int(b)) for loc, kw, b in kw_rows}
        for locale, expected_kw, expected_bytes in EXPECTED_LOCALE_KEYWORDS:
            self.assertIn(locale, by_locale, f"Missing locale '{locale}' keyword row")
            kw, stated_bytes = by_locale[locale]
            actual_bytes = len(kw.encode("utf-8"))
            if kw != expected_kw:
                violations.append(f"{locale} keywords mismatch: got {kw!r}")
            if actual_bytes != stated_bytes or actual_bytes != expected_bytes:
                violations.append(
                    f"{locale} UTF-8 bytes mismatch: actual={actual_bytes}, stated={stated_bytes}, expected={expected_bytes}"
                )
            if actual_bytes > 100:
                violations.append(f"{locale} keywords exceed 100 UTF-8 bytes ({actual_bytes})")
            if "$" in kw:
                violations.append(f"Price '$' found in {locale} keywords")
            violations.extend(_check_trademarks(kw, f"{locale} keywords"))
            for tok in (p.strip() for p in kw.split(",")):
                if len(tok) <= 2:
                    violations.append(f"{locale} keyword token <= 2 chars: '{tok}'")

        desc_match = re.search(
            r"^##\s+App Store Description\s*$(.+?)^##\s+",
            text,
            flags=re.MULTILINE | re.DOTALL,
        )
        if not desc_match:
            violations.append("Missing '## App Store Description' section in docs/APP-STORE.md")
        else:
            desc = desc_match.group(1)
            if "$" in desc:
                violations.append("Price '$' found in App Store Description")
            violations.extend(_check_trademarks(desc, "App Store Description"))

        self.assertEqual(violations, [], "\n".join(violations))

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
            "pages: write",
            "id-token: write",
            "actions/checkout@v4",
            "actions/configure-pages@v5",
            "actions/upload-pages-artifact@v3",
            "path: site",
            "actions/deploy-pages@v4",
        ):
            self.assertIn(needle, wf, f"pages.yml missing '{needle}'")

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
            for tok in ("<script", "@import", "http://", "https://", "<image"):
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

        if not PAGES_WORKFLOW.is_file() or "path: site" not in PAGES_WORKFLOW.read_text(encoding="utf-8"):
            violations.append(".github/workflows/pages.yml missing or does not deploy 'path: site'")

        self.assertEqual(violations, [], "\n".join(violations))

    def test_png_parser_rejects_alpha_and_trns(self) -> None:
        self.assertEqual(_parse_opaque_png_bytes(_make_synthetic_png(16, 16, 2), "rgb"), (16, 16, 2))
        self.assertEqual(_parse_opaque_png_bytes(_make_synthetic_png(16, 16, 0), "gray"), (16, 16, 0))
        for bad_label, bad_bytes in (
            ("rgba", _make_synthetic_png(16, 16, 6)),
            ("gray_alpha", _make_synthetic_png(16, 16, 4)),
            ("palette", _make_synthetic_png(16, 16, 3)),
            ("rgb_trns", _make_synthetic_png(16, 16, 2, extra_chunks=((b"tRNS", b"\x00\x00\x00\x00\x00\x00"),))),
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
