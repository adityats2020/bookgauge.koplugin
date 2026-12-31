"""Static contract tests for BookGauge, AnnotationSync, and KOSync Batch Sync Lua code."""

from __future__ import annotations

import re
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
BG_DIR = ROOT


def _exported_functions(lua_path: Path) -> set[str]:
    text = lua_path.read_text(encoding="utf-8")
    return set(re.findall(r"function\s+M\.([A-Za-z0-9_]+)\s*\(", text))


def _called_functions(lua_path: Path, alias: str) -> set[str]:
    text = lua_path.read_text(encoding="utf-8")
    return set(re.findall(rf"\b{re.escape(alias)}\.([A-Za-z0-9_]+)\s*\(", text))


def test_no_duplicate_module_functions() -> None:
    for fname in ("bg_store.lua", "bg_meta.lua", "bg_enrich.lua"):
        text = (BG_DIR / fname).read_text(encoding="utf-8")
        names = re.findall(r"function\s+M\.([A-Za-z0-9_]+)\s*\(", text)
        dups = sorted({n for n in names if names.count(n) > 1})
        assert not dups, f"{fname} has duplicate function definitions: {dups}"


def test_bookgauge_store_calls_all_exist() -> None:
    exported = _exported_functions(BG_DIR / "bg_store.lua")
    for fname in ("main.lua", "bg_meta.lua", "bg_enrich.lua"):
        called = _called_functions(BG_DIR / fname, "Store")
        missing = sorted(called - exported)
        assert not missing, f"{fname} calls undefined Store functions: {missing}"


def test_bookgauge_meta_calls_all_exist() -> None:
    exported = _exported_functions(BG_DIR / "bg_meta.lua")
    for fname in ("main.lua", "bg_enrich.lua"):
        called = _called_functions(BG_DIR / fname, "Meta")
        missing = sorted(called - exported)
        assert not missing, f"{fname} calls undefined Meta functions: {missing}"


def test_bookgauge_enrich_calls_all_exist() -> None:
    exported = _exported_functions(BG_DIR / "bg_enrich.lua")
    called = _called_functions(BG_DIR / "main.lua", "Enrich")
    missing = sorted(called - exported)
    assert not missing, f"main.lua calls undefined Enrich functions: {missing}"


def test_bookgauge_no_user_facing_tier_jargon() -> None:
    src = (BG_DIR / "main.lua").read_text(encoding="utf-8")
    # Every localized UI string _("...") must never expose internal "Tier" or "T1:/T2:/T3:" labels
    ui_strings = re.findall(r'_\(\s*"([^"]*)"\s*\)', src)
    offending = [s for s in ui_strings if re.search(r"\b(?:tier|t[123]:)\b", s, flags=re.IGNORECASE)]
    assert not offending, f"User-facing UI strings contain internal 'Tier' jargon: {offending}"
    assert "T1:" not in src and "T2:" not in src and "T3:" not in src


def test_bookgauge_1000_book_sync_hardening_present() -> None:
    enrich_src = (BG_DIR / "bg_enrich.lua").read_text(encoding="utf-8")
    main_src = (BG_DIR / "main.lua").read_text(encoding="utf-8")
    assert "local function nonBlockingWait(" in enrich_src
    assert "function M.enrichBatchHardcover(" in enrich_src
    assert "not_found = true" in enrich_src
    assert "NEG_CACHE_TTL" in main_src
    # QA Bug #1 regression guard: expired negative-cache entries must NOT be skipped by schema_ok alone
    assert "not existing.not_found and cached_rank >= target_rank and schema_ok" in main_src
    assert "use_hc_batch" in main_src
    assert "Enrich.enrichBatchHardcover(" in main_src


def test_bookgauge_native_quick_open_and_zenos_compat() -> None:
    main_src = (BG_DIR / "main.lua").read_text(encoding="utf-8")
    store_src = (BG_DIR / "bg_store.lua").read_text(encoding="utf-8")
    # 1. Native KOReader 1-tap Main (☰) menu shortcut + Open on Startup
    assert "menu_items.bookgauge_quick_open =" in main_src
    assert 'sorting_hint = "main"' in main_src
    assert "Store.isOpenOnStartup()" in main_src
    assert "function M.isOpenOnStartup()" in store_src
    # 2. Zero-patch ZenOS Library button hook
    assert "__ZEN_UI_NAVBAR_OPEN_TAB" in main_src
    assert 'tab_id == "books"' in main_src
    assert "Store.isTakeoverZenLibrary()" in main_src
    assert "function M.isTakeoverZenLibrary()" in store_src
