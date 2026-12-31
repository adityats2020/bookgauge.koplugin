#!/usr/bin/env python3
"""Static security, portability, and feature-invariant tests for KOReader Lua plugins (no ADB required)."""

from __future__ import annotations

import re
import unittest
from pathlib import Path

REPO_ROOT = Path(__file__).resolve().parent.parent
BG_DIR = REPO_ROOT


class TestBookGaugeStatic(unittest.TestCase):
    def setUp(self) -> None:
        self.bg_store = (BG_DIR / "bg_store.lua").read_text(encoding="utf-8")
        self.bg_meta = (BG_DIR / "bg_meta.lua").read_text(encoding="utf-8")
        self.bg_enrich = (BG_DIR / "bg_enrich.lua").read_text(encoding="utf-8")
        self.bg_main = (BG_DIR / "main.lua").read_text(encoding="utf-8")

    def test_security_tls_and_headers_in_bg_enrich(self) -> None:
        self.assertIn('req.verify = "peer"', self.bg_enrich)
        self.assertIn('"data/ca-bundle.crt"', self.bg_enrich)
        self.assertIn('["x-goog-api-key"]', self.bg_enrich)
        self.assertNotIn(":generateContent?key=", self.bg_enrich)
        self.assertIn("validateBaseUrl", self.bg_enrich)
        self.assertIn("scrubSecrets", self.bg_enrich)

    def test_security_sandboxed_config_loader_in_bg_store(self) -> None:
        self.assertNotRegex(self.bg_store, r"\bpcall\s*\(\s*dofile\b")
        self.assertIn("setfenv(fn, {})", self.bg_store)
        self.assertIn("content:byte(1) == 27", self.bg_store)
        self.assertIn('isTrue("auto_sync_online")', self.bg_store)

    def test_portability_no_hardcoded_nook_books_root(self) -> None:
        self.assertNotIn("/storage/emulated/0/NOOK", self.bg_store)
        self.assertIn("Device.home_dir", self.bg_store)
        self.assertIn("DataStorage:getDataDir()", self.bg_store)

    def test_scaling_and_ux_features_present(self) -> None:
        # Memoized path normalization + deferred batch flush + schema version
        self.assertIn("CACHE_SCHEMA_VERSION", self.bg_store)
        self.assertIn("function M.flushCache()", self.bg_store)
        self.assertIn("local _norm_cache = {}", self.bg_store)
        self.assertIn("function M.getViewStyle(", self.bg_store)
        self.assertIn("function M.getSeriesMode()", self.bg_store)

        # Canonical moods, A-Z authors, nested series, search, no XXXp on cards
        self.assertIn("CANONICAL_MOOD_RULES", self.bg_meta)
        self.assertIn("function M.classifyCanonicalMood(", self.bg_meta)
        self.assertIn("function M.searchBooks(", self.bg_meta)
        self.assertIn("subseries_index", self.bg_meta)
        self.assertNotIn("Community Moods:", self.bg_meta)
        self.assertNotIn('tostring(meta.pages) .. "p"', self.bg_meta)

        # Batch AI enrichment + adaptive 429 retry
        self.assertIn("function M.enrichBatchAI(", self.bg_enrich)
        self.assertIn('"subseries"', self.bg_enrich)
        self.assertIn('http 429', self.bg_enrich.lower())

        # UI controls: Responsive footer, Layout (List/Grid), Discover, Search, Sort, Filter toggle, Series Display, Force Re-Sync, Re-Sync Book
        self.assertIn("function GenreGridScreen:buildListRow(", self.bg_main)
        self.assertIn("function BookCardsScreen:showSortPicker(", self.bg_main)
        self.assertIn("local function showSearchDialog(", self.bg_main)
        self.assertIn("local function buildUnreadToggle(", self.bg_main)
        self.assertIn("local function buildResponsiveFooter(", self.bg_main)
        self.assertIn('_("Filter ✓")', self.bg_main)
        self.assertIn('_("Filter & Discover', self.bg_main)
        self.assertIn('_("Choose Genre")', self.bg_main)
        self.assertIn('_("Layout")', self.bg_main)
        self.assertIn('_("No unread books found.")', self.bg_main)
        self.assertIn("Series Display", self.bg_main)
        self.assertIn("Force Re-Sync All Metadata", self.bg_main)
        self.assertIn("Re-Sync Book", self.bg_main)

    def test_no_undefined_is_list_in_bookcards_footer(self) -> None:
        # BookCardsScreen should not reference GenreGridScreen's local `is_list`
        m = re.search(
            r"function BookCardsScreen:buildUI\(\)(.*?)^local GenreGridScreen",
            self.bg_main,
            re.DOTALL | re.MULTILINE,
        )
        self.assertIsNotNone(m)
        self.assertNotIn("is_list", m.group(1))


if __name__ == "__main__":
    unittest.main()
