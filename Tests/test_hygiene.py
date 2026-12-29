from pathlib import Path
import plistlib
import re
import unittest

ROOT = Path(__file__).resolve().parent.parent
SOURCES_DIR = ROOT / "Sources"
SHRINKROLL_CORE_DIR = SOURCES_DIR / "ShrinkrollCore"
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

TRADEMARK_BLOCKLIST = (
    "fuelly",
    "discord",
    "proraw",
    "prores",
    "carfax",
    "drivvo",
    "swipewipe",
    "cleanerguru",
    "cleaner guru",
    "clever cleaner",
    "cleanup",
    "lubelogger",
    "road trip",
    "simply auto",
    "keepauto",
    "wrenchtime",
    "slidebox",
    "sponge",
    "shrink vids",
    "kompresso",
    "selects",
    "kompakt",
    "iphone",
    "ipad",
    "icloud",
    "whatsapp",
    "instagram",
    "tiktok",
)

REQUIRED_API_REASONS = {
    "NSPrivacyAccessedAPICategoryUserDefaults": "CA92.1",
    "NSPrivacyAccessedAPICategoryFileTimestamp": "C617.1",
    "NSPrivacyAccessedAPICategoryDiskSpace": "E174.1",
}


def _strip_swift_comments_and_strings(source: str) -> str:
    """Strip Swift // line comments, nested /* */ block comments, and string literals.

    Comments and literal text are replaced with whitespace (preserving newlines).
    Code inside string interpolations (\\(...) and \\#(...)) is preserved for scanning.
    """
    out: list[str] = []
    # Stack entries: ("code", paren_depth, is_interpolation) or ("string", hashes, is_multiline)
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


def _extract_backtick_field(text: str, patterns: tuple[str, ...]) -> str | None:
    for pattern in patterns:
        match = re.search(pattern, text, flags=re.IGNORECASE | re.MULTILINE)
        if match:
            return match.group(1)
    return None


def _check_trademarks(text: str, context: str) -> list[str]:
    violations: list[str] = []
    low = text.lower()
    for term in TRADEMARK_BLOCKLIST:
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
            "/* // */ asset.value(forKey: \"fileSize\")",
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
            "/* outer /* nested */ still comment value(forKey: \"x\") nonisolated(unsafe) */\nlet ok = true\n",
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

    def test_strip_swift_comments_and_strings_edge_cases(self) -> None:
        self.assertEqual(
            _strip_swift_comments_and_strings("a/* b /* c */ d */e").strip(),
            "a e",
        )
        self.assertNotIn(
            "secret",
            _strip_swift_comments_and_strings('let s = "secret café 📸"'),
        )
        self.assertIn(
            "kept",
            _strip_swift_comments_and_strings('let s = "hidden \\(kept) hidden"'),
        )
        self.assertNotIn(
            "ignored",
            _strip_swift_comments_and_strings('let s = "ignored \\\\(also_ignored)"'),
        )
        self.assertNotIn(
            "raw",
            _strip_swift_comments_and_strings('let s = ##"raw "# /* not comment */"##'),
        )
        self.assertNotIn(
            "comment",
            _strip_swift_comments_and_strings('let s = ##"raw "# /* not comment */"##'),
        )
        self.assertIn(
            "rawExpr",
            _strip_swift_comments_and_strings('let s = #"raw \\#(rawExpr) end"#'),
        )
        self.assertIn(
            "deepExpr",
            _strip_swift_comments_and_strings('let s = "outer \\("inner \\(deepExpr)")"'),
        )
        self.assertNotIn(
            "embedded",
            _strip_swift_comments_and_strings(
                'let s = """\n"a"\n""b""\n\\"\\"\\"\nembedded value(forKey: "k")\n"""'
            ),
        )
        self.assertNotIn(
            "secret",
            _strip_swift_comments_and_strings(
                'let s = #"""\nsecret """ still inside\n"""#'
            ),
        )
        self.assertNotIn(
            "unclosed",
            _strip_swift_comments_and_strings("let a = 1 /* unclosed comment"),
        )
        self.assertEqual(
            _strip_swift_comments_and_strings("let a = 1 /*/").strip(),
            "let a = 1",
        )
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

        title = _extract_backtick_field(
            text,
            (
                r"^-\s*\*\*(?:App Store\s+)?(?:Name|Title)[^:]*:\*\*\s*`([^`]+)`",
                r"^\*\*(?:App Store\s+)?(?:Name|Title)[^:]*:\*\*\s*`([^`]+)`",
            ),
        )
        subtitle = _extract_backtick_field(
            text,
            (
                r"^-\s*\*\*Subtitle[^:]*:\*\*\s*`([^`]+)`",
                r"^\*\*Subtitle[^:]*:\*\*\s*`([^`]+)`",
            ),
        )
        keywords = _extract_backtick_field(
            text,
            (
                r"^-\s*\*\*Keywords[^:]*:\*\*\s*`([^`]+)`",
                r"^\*\*Keywords[^:]*:\*\*\s*`([^`]+)`",
            ),
        )

        violations: list[str] = []

        if title is None:
            violations.append("Missing Name/Title line in docs/APP-STORE.md")
        else:
            if "$" in title:
                violations.append(f"Price '$' found in Title: {title}")
            if len(title) > 30:
                violations.append(f"Title exceeds 30 chars ({len(title)}): {title}")
            violations.extend(_check_trademarks(title, "Title"))

        if subtitle is None:
            violations.append("Missing Subtitle line in docs/APP-STORE.md")
        else:
            if "$" in subtitle:
                violations.append(f"Price '$' found in Subtitle: {subtitle}")
            if len(subtitle) > 30:
                violations.append(f"Subtitle exceeds 30 chars ({len(subtitle)}): {subtitle}")
            violations.extend(_check_trademarks(subtitle, "Subtitle"))

        if keywords is None:
            violations.append("Missing Keywords line in docs/APP-STORE.md")
        else:
            if "$" in keywords:
                violations.append(f"Price '$' found in Keywords: {keywords}")
            kw_bytes = len(keywords.encode("utf-8"))
            if kw_bytes > 100:
                violations.append(f"Keywords exceed 100 UTF-8 bytes ({kw_bytes}): {keywords}")
            violations.extend(_check_trademarks(keywords, "Keywords"))
            for token in (part.strip() for part in keywords.split(",")):
                if len(token) <= 2:
                    violations.append(f"Keyword token <= 2 chars: '{token}'")

        self.assertEqual(violations, [], "\n".join(violations))


if __name__ == "__main__":
    unittest.main()
