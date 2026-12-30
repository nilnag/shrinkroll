from pathlib import Path
import plistlib
import re
import unittest

ROOT = Path(__file__).resolve().parent.parent
SOURCES_DIR = ROOT / "Sources"
SHRINKROLL_CORE_DIR = SOURCES_DIR / "ShrinkrollCore"
SHRINKROLL_APP_DIR = SOURCES_DIR / "ShrinkrollApp"
PACKAGE_SWIFT = ROOT / "Package.swift"
PRIVACY_MANIFEST = ROOT / "PrivacyInfo.xcprivacy"
APP_STORE_DOC = ROOT / "docs" / "APP-STORE.md"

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
ALLOWED_APP_IMPORTS = frozenset({
    "AVFoundation",
    "AVKit",
    "CoreGraphics",
    "CoreLocation",
    "CoreMedia",
    "CoreVideo",
    "Foundation",
    "ImageIO",
    "Network",
    "Observation",
    "Photos",
    "PhotosUI",
    "ShrinkrollCore",
    "StoreKit",
    "SwiftUI",
    "UIKit",
    "UniformTypeIdentifiers",
    "VideoToolbox",
    "Vision",
    "os",
})

TRADEMARK_BLOCKLIST = (
    "fuelly", "discord", "proraw", "prores", "carfax", "drivvo", "swipewipe",
    "cleanerguru", "cleaner guru", "clever cleaner", "cleanup", "lubelogger",
    "road trip", "simply auto", "keepauto", "wrenchtime", "slidebox", "sponge",
    "shrink vids", "kompresso", "selects", "kompakt", "iphone", "ipad", "icloud",
    "whatsapp", "instagram", "tiktok",
)

DESCRIPTION_EXTRA_TRADEMARKS = (
    "voiceover",
    "apple vision",
    "live photos",
    "github",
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


def _scan_imports_against_allowlist(
    path_label: str, source: str, allowed: frozenset[str], scope_label: str
) -> list[str]:
    code = _strip_swift_comments_and_strings(source)
    violations: list[str] = []
    for match in SWIFT_IMPORT_PATTERN.finditer(code):
        module = re.sub(r"\s+", "", match.group(1)).replace("`", "")
        if module not in allowed:
            violations.append(
                f"{path_label}: {scope_label} import not allowed: 'import {module}'"
            )
    return violations


def _scan_core_imports(path_label: str, source: str) -> list[str]:
    return _scan_imports_against_allowlist(
        path_label, source, ALLOWED_CORE_IMPORTS, "ShrinkrollCore"
    )


def _scan_app_imports(path_label: str, source: str) -> list[str]:
    return _scan_imports_against_allowlist(
        path_label, source, ALLOWED_APP_IMPORTS, "ShrinkrollApp"
    )


def _scan_package_dependencies(source: str) -> list[str]:
    code = _strip_swift_comments_and_strings(source)
    violations: list[str] = []
    if re.search(r"\.\s*package\s*\(", code):
        violations.append("Package.swift: external .package(...) dependency is forbidden")
    if re.search(r"\bdependencies\s*:\s*\[[^\]]*\.\s*package", code, flags=re.DOTALL):
        violations.append("Package.swift: external package dependency list is forbidden")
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


def _check_trademarks(
    text: str, context: str, extra_terms: tuple[str, ...] = ()
) -> list[str]:
    violations: list[str] = []
    low = text.lower()
    for term in TRADEMARK_BLOCKLIST + extra_terms:
        if re.search(rf"(?<![a-z]){re.escape(term)}(?![a-z])", low):
            violations.append(f"Blocked trademark/competitor '{term}' in {context}: {text}")
    return violations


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

    def test_shrinkroll_app_imports_only_allowed_apple_frameworks(self) -> None:
        app_files = sorted(SHRINKROLL_APP_DIR.rglob("*.swift"))
        self.assertGreater(
            len(app_files), 0, "Expected Swift source files under Sources/ShrinkrollApp/"
        )

        violations: list[str] = []
        for path in app_files:
            rel = path.relative_to(ROOT).as_posix()
            violations.extend(_scan_app_imports(rel, path.read_text(encoding="utf-8")))

        self.assertEqual(violations, [], "\n".join(violations))

        for bad_sdk in (
            "import GoogleMobileAds",
            "import FirebaseAnalytics",
            "import AdSupport",
            "import AppTrackingTransparency",
            "import AdServices",
        ):
            self.assertTrue(
                _scan_app_imports("SDKProbe.swift", bad_sdk),
                f"App import allowlist failed to reject: {bad_sdk}",
            )

    def test_package_swift_has_zero_external_dependencies(self) -> None:
        self.assertTrue(PACKAGE_SWIFT.is_file(), "Missing Package.swift")
        self.assertEqual(_scan_package_dependencies(PACKAGE_SWIFT.read_text(encoding="utf-8")), [])
        self.assertTrue(
            _scan_package_dependencies(
                'dependencies: [.package(url: "https://example.com/sdk.git", from: "1.0.0")]'
            )
        )
        self.assertEqual(
            _scan_package_dependencies('// .package(url: "https://example.com/commented.git")'),
            [],
        )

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
            violations.extend(_check_trademarks(desc, "App Store Description", DESCRIPTION_EXTRA_TRADEMARKS))

        self.assertEqual(violations, [], "\n".join(violations))

        for bad_phrase in (
            "built for VoiceOver",
            "using Apple Vision feature prints",
            "skips Live Photos",
            "published on GitHub",
        ):
            self.assertTrue(
                _check_trademarks(bad_phrase, "regression-probe", DESCRIPTION_EXTRA_TRADEMARKS),
                f"Description trademark check failed to catch: {bad_phrase}",
            )


if __name__ == "__main__":
    unittest.main()
