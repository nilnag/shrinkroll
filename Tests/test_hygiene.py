from pathlib import Path
import plistlib
import re
import unittest

ROOT = Path(__file__).resolve().parent.parent
SOURCES_DIR = ROOT / "Sources"
PRIVACY_MANIFEST = ROOT / "PrivacyInfo.xcprivacy"
APP_STORE_DOC = ROOT / "docs" / "APP-STORE.md"

FORBIDDEN_SWIFT_PATTERNS = (
    (r"value\s*\(\s*forKey", "value(forKey"),
    (r"@unchecked\s+Sendable\b", "@unchecked Sendable"),
    (r"\bSubscriptionStoreView\b", "SubscriptionStoreView"),
    (r"\bStoreView\b", "StoreView"),
    (r"\bPurchaseResult\b", "PurchaseResult"),
    (r"\bProduct\.products\b", "Product.products"),
    (r"\bTransaction\.currentEntitlements\b", "Transaction.currentEntitlements"),
    (r"\bSKStoreReviewController\b", "SKStoreReviewController"),
)

ADDITIONAL_IAP_PATTERNS = (
    (r"\bTransaction\.updates\b", "Transaction.updates"),
    (r"\bProduct\.SubscriptionInfo\b", "Product.SubscriptionInfo"),
    (r"\bAppStore\.showManageSubscriptions\b", "AppStore.showManageSubscriptions"),
    (r"\bAppStore\.sync\b", "AppStore.sync"),
    (r"\.purchase\s*\(", ".purchase("),
    (r"\bSKPayment\b", "SKPayment"),
    (r"\bSKProductsRequest\b", "SKProductsRequest"),
)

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


def _strip_swift_comments(source: str) -> str:
    """Remove // line comments and /* ... */ block comments while preserving string literals."""
    pattern = re.compile(
        r'"""[\s\S]*?"""|"(?:\\.|[^"\\])*"|//[^\n]*|/\*[\s\S]*?\*/'
    )

    def repl(match: re.Match[str]) -> str:
        text = match.group(0)
        if text.startswith("//") or text.startswith("/*"):
            return ""
        return text

    return pattern.sub(repl, source)


def _scan_swift_source(path_label: str, source: str) -> list[str]:
    violations: list[str] = []
    code = _strip_swift_comments(source)

    for pattern, label in FORBIDDEN_SWIFT_PATTERNS:
        if re.search(pattern, code):
            violations.append(f"{path_label}: forbidden token '{label}'")

    if re.search(r"\bimport\s+StoreKit\b", code):
        if "AppStore.requestReview(in:" not in code:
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

    def test_swift_scanner_catches_forbidden_tokens_and_allows_review_only_storekit(self) -> None:
        bad_samples = [
            "asset.value(forKey: \"fileSize\")",
            "final class Foo: @unchecked Sendable {}",
            "SubscriptionStoreView(groupID: \"x\")",
            "StoreView(ids: [])",
            "let r: PurchaseResult = .pending",
            "let products = try await Product.products(for: [\"id\"])",
            "for await tx in Transaction.currentEntitlements { _ = tx }",
            "SKStoreReviewController.requestReview()",
            "import StoreKit\nfunc buy() { _ = AppStore.sync }",
            "import StoreKit\nlet x = 1",
        ]
        for sample in bad_samples:
            self.assertTrue(_scan_swift_source("probe.swift", sample), f"Failed to flag: {sample}")

        allowed_review = (
            "import StoreKit\n"
            "func prompt(scene: UIWindowScene) { AppStore.requestReview(in: scene) }\n"
        )
        self.assertEqual(_scan_swift_source("Review.swift", allowed_review), [])

        comment_only = "// Never call value(forKey:) or use @unchecked Sendable.\nlet ok = true\n"
        self.assertEqual(_scan_swift_source("Safe.swift", comment_only), [])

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
