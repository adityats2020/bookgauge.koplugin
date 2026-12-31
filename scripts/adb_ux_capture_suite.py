#!/usr/bin/env python3
"""
Comprehensive UX & Setup-Screenshot ADB Test Suite for bookgauge.koplugin (Suites A-O).
Run all suites or a subset:
    python scripts/adb_ux_capture_suite.py --suites F,J,N,O
"""

from __future__ import annotations

import argparse
import hashlib
import os
import shlex
import subprocess
import sys
import tempfile
import time
import zipfile
from pathlib import Path

REPO_ROOT = Path(__file__).resolve().parent.parent
PLUGIN_LOCAL = REPO_ROOT
PLUGIN_REMOTE = "/sdcard/koreader/plugins/bookgauge.koplugin"
OUT_DIR = REPO_ROOT / "ux_test_screenshots"
SETTINGS_REMOTE = "/sdcard/koreader/settings/bookgauge.lua"
ADB_SERIAL: str | None = None
BOOKSHELF_SHA256: str | None = None
ALLOW_UNVERIFIED_DOWNLOAD: bool = False

# 1404x1872 Nook GlowLight coordinates
C = {
    "sui_library": (160, 1750),
    "top_menu": (700, 30),
    "native_tools_tab": (430, 55),
    "bookshelf_tools_tab": (590, 75),
    "native_tools_next": (870, 1370),
    "native_bookgauge_row": (300, 1140),
    "submenu_row1": (300, 185),
    "submenu_row3_sync": (300, 425),
    "submenu_row4_genre_src": (300, 785),
    "submenu_row5_manage_coll": (300, 905),
    "submenu_row6_tokens": (300, 1025),
    "tier1_tab_length": (555, 75),
    "tier2_tab_moods": (700, 75),
    "tier3_tab_effort": (545, 75),
    "tile_top_right": (1020, 420),
    "first_book_row": (700, 360),
    "footer_unread_btn": (880, 1765),
}


def adb(*args: str, check: bool = True) -> subprocess.CompletedProcess[str]:
    cmd = ["adb"]
    if ADB_SERIAL:
        cmd.extend(["-s", ADB_SERIAL])
    cmd.extend(args)
    return subprocess.run(cmd, check=check, capture_output=True, text=True)


def build_test_epub(
    out_path: Path,
    title: str,
    author: str,
    series: str | None = None,
    series_index: str | None = None,
    subjects: list[str] | None = None,
    description: str | None = None,
) -> Path:
    meta_bits = [f"<dc:title>{title}</dc:title>", f"<dc:creator>{author}</dc:creator>"]
    for subj in (subjects or []):
        meta_bits.append(f"<dc:subject>{subj}</dc:subject>")
    if description:
        meta_bits.append(f"<dc:description>{description}</dc:description>")
    if series:
        meta_bits.append(f'<meta name="calibre:series" content="{series}"/>')
    if series_index:
        meta_bits.append(f'<meta name="calibre:series_index" content="{series_index}"/>')
    opf = (
        '<?xml version="1.0" encoding="utf-8"?>'
        '<package xmlns="http://www.idpf.org/2007/opf" version="2.0">'
        '<metadata xmlns:dc="http://purl.org/dc/elements/1.1/">'
        + "".join(meta_bits)
        + '</metadata><manifest><item id="c1" href="ch1.xhtml" media-type="application/xhtml+xml"/></manifest>'
        '<spine><itemref idref="c1"/></spine></package>'
    )
    with zipfile.ZipFile(out_path, "w", zipfile.ZIP_DEFLATED) as zf:
        zf.writestr("mimetype", "application/epub+zip")
        zf.writestr(
            "META-INF/container.xml",
            '<?xml version="1.0"?><container version="1.0" xmlns="urn:oasis:names:tc:opendocument:xmlns:container">'
            '<rootfiles><rootfile full-path="content.opf" media-type="application/oebps-package+xml"/></rootfiles></container>',
        )
        zf.writestr("content.opf", opf)
        zf.writestr("ch1.xhtml", "<html xmlns='http://www.w3.org/1999/xhtml'><body><p>Test</p></body></html>")
    return out_path


def lua_escape(value: str) -> str:
    return (
        value.replace("\\", "\\\\")
        .replace('"', '\\"')
        .replace("\n", "\\n")
        .replace("\r", "\\r")
    )


def safe_extract_zip(zpath: Path, dest: Path) -> None:
    dest_resolved = dest.resolve()
    with zipfile.ZipFile(zpath, "r") as zf:
        for member in zf.infolist():
            target = (dest_resolved / member.filename).resolve()
            if not target.is_relative_to(dest_resolved):
                raise ValueError(f"Zip Slip attempt blocked: {member.filename!r}")
        zf.extractall(dest_resolved)


def assert_remote_contains(remote_path: str, needle: str, label: str) -> None:
    content = adb("shell", f"cat {shlex.quote(remote_path)}", check=False).stdout
    if needle not in content:
        raise AssertionError(f"Assertion failed ({label}): {needle!r} not found in {remote_path}")
    print(f"  [ASSERT] {label} -> OK")


def push_settings(debug_mode: bool, debug_tier: str, hide_finished: bool = False) -> None:
    content = (
        "-- /storage/emulated/0/koreader/settings/bookgauge.lua\n"
        "return {\n"
        f'    ["debug_mode"] = {str(debug_mode).lower()},\n'
        f'    ["debug_tier"] = "{debug_tier}",\n'
        f'    ["hide_finished"] = {str(hide_finished).lower()},\n'
        "}\n"
    )
    with tempfile.NamedTemporaryFile("w", suffix=".lua", delete=False, encoding="utf-8", newline="\n") as f:
        f.write(content)
        tmp = Path(f.name)
    try:
        adb("push", str(tmp), SETTINGS_REMOTE)
    finally:
        tmp.unlink(missing_ok=True)


def restart_koreader(wait_s: float = 7.5) -> None:
    adb("shell", "am force-stop org.koreader.launcher && monkey -p org.koreader.launcher -c android.intent.category.LAUNCHER 1")
    time.sleep(wait_s)


def tap(key: str, wait_s: float = 1.5) -> None:
    if key == "top_menu":
        adb("shell", "input swipe 700 10 700 450 200")
    else:
        x, y = C[key]
        adb("shell", f"input tap {x} {y}")
    time.sleep(wait_s)


def hold(key: str, duration_ms: int = 900, wait_s: float = 1.2) -> None:
    x, y = C[key]
    adb("shell", f"input swipe {x} {y} {x} {y} {duration_ms}")
    time.sleep(wait_s)


def snap(name: str) -> tuple[str, int]:
    OUT_DIR.mkdir(parents=True, exist_ok=True)
    local = OUT_DIR / f"{name}.png"
    adb("shell", "screencap -p /sdcard/_ux_tmp.png")
    adb("pull", "/sdcard/_ux_tmp.png", str(local))
    adb("shell", "rm -f /sdcard/_ux_tmp.png")
    data = local.read_bytes()
    if not data.startswith(b"\x89PNG\r\n\x1a\n") or len(data) < 5000:
        raise AssertionError(f"Invalid/blank screenshot for {name}: {len(data)} bytes")
    digest = hashlib.sha256(data).hexdigest()[:10]
    err = adb("shell", "cat /sdcard/koreader/bookgauge_err.txt /sdcard/koreader/crash.log 2>/dev/null", check=False).stdout.strip()
    if err:
        raise AssertionError(f"Error detected after {name}:\n{err}")
    print(f"  [PASS] {name:28s} -> {len(data):>7d} bytes (sha256={digest})")
    return digest, len(data)


def deploy_plugin() -> None:
    print("Deploying all 5 bookgauge.koplugin files...")
    for fname in ("_meta.lua", "bg_store.lua", "bg_meta.lua", "bg_enrich.lua", "main.lua"):
        adb("push", str(PLUGIN_LOCAL / fname), f"{PLUGIN_REMOTE}/{fname}")
    adb("shell", "rm -f /sdcard/koreader/bookgauge_err.txt /sdcard/koreader/crash.log")


def run_tier_suite() -> None:
    print("\n=== Suite A: All 3 Tiers (Zero-Setup, Hardcover, Full AI) ===")

    # Tier 1: Zero-Setup (debug_mode=True so debug_tier="tier1" actually takes effect!)
    adb("shell", "am force-stop org.koreader.launcher")
    push_settings(debug_mode=True, debug_tier="tier1")
    restart_koreader()
    tap("sui_library", 2.0)
    snap("a1_tier1_genres")
    tap("tier1_tab_length", 2.0)
    snap("a2_tier1_length_buckets")
    tap("tile_top_right", 2.0)
    snap("a3_tier1_book_cards")

    # Tier 2: Hardcover Community (debug_mode=True so debug_tier="tier2" actually takes effect!)
    adb("shell", "am force-stop org.koreader.launcher")
    push_settings(debug_mode=True, debug_tier="tier2")
    restart_koreader()
    tap("sui_library", 2.0)
    tap("tier2_tab_moods", 2.0)
    snap("a4_tier2_moods_grid")
    tap("tile_top_right", 2.0)
    snap("a5_tier2_book_cards")

    # Tier 3: Full AI + Unread toggle + Hold-to-Preview
    adb("shell", "am force-stop org.koreader.launcher")
    push_settings(debug_mode=False, debug_tier="tier3")
    restart_koreader()
    tap("sui_library", 2.0)
    tap("tier3_tab_effort", 2.0)
    snap("a6_tier3_effort_grid")
    tap("tile_top_right", 2.0)
    snap("a7_tier3_book_cards")
    hold("first_book_row", 900, 1.5)
    snap("a8_tier3_hold_preview")


def run_native_suite() -> None:
    print("\n=== Suite B: Native KOReader (Tools Menu + Token Setup Submenu) ===")
    adb("shell", "am force-stop org.koreader.launcher")
    adb("shell", "if [ -d /sdcard/koreader/plugins/simpleui.koplugin ]; then mv /sdcard/koreader/plugins/simpleui.koplugin /sdcard/koreader/plugins/simpleui.koplugin.off; fi")
    push_settings(debug_mode=False, debug_tier="auto")
    restart_koreader(8.0)
    adb("shell", "input tap 700 1500 && sleep 0.6")
    tap("top_menu", 1.2)
    tap("native_tools_tab", 1.0)
    tap("native_tools_next", 1.0)
    snap("b1_native_tools_entry")
    tap("native_bookgauge_row", 1.0)
    snap("b2_native_bookgauge_submenu")
    # Native UI Settings: Genre Source submenu
    tap("submenu_row4_genre_src", 1.0)
    snap("b4_native_genre_source")
    # Close & reopen Book Mood Browser -> Configure Tokens (Tier 2 & 3) -> Detected Credentials Status
    adb("shell", "input tap 700 1500 && sleep 0.6")
    tap("top_menu", 1.0)
    tap("native_tools_tab", 0.8)
    tap("native_tools_next", 0.8)
    tap("native_bookgauge_row", 1.0)
    tap("submenu_row6_tokens", 1.0)
    snap("b5_native_tokens_submenu")
    adb("shell", "input tap 300 400 && sleep 1.0")
    snap("b6_native_credentials_status")
    # Dismiss InfoMessage, reopen Book Mood Browser -> Open Book Mood Browser
    adb("shell", "input tap 700 1500 && sleep 0.6")
    tap("top_menu", 1.0)
    tap("native_tools_tab", 0.8)
    tap("native_tools_next", 0.8)
    tap("native_bookgauge_row", 1.0)
    tap("submenu_row1", 2.0)
    snap("b3_native_bookgauge_open")


def run_bookshelf_suite() -> None:
    print("\n=== Suite C: Bookshelf (bookshelf.koplugin + BookGauge) ===")
    import urllib.request
    import zipfile

    sc = Path(tempfile.gettempdir()) / "bookgauge_bookshelf_cache"
    sc.mkdir(parents=True, exist_ok=True)
    ex = sc / "bookshelf_ex"
    if not ex.exists():
        expected_sha = (BOOKSHELF_SHA256 or os.environ.get("BOOKSHELF_ZIP_SHA256", "")).strip().lower()
        if not expected_sha and not ALLOW_UNVERIFIED_DOWNLOAD:
            raise RuntimeError(
                "Refusing unverified remote download of bookshelf.koplugin. "
                "Provide --bookshelf-sha256 <sha256> (or BOOKSHELF_ZIP_SHA256) or pass --allow-unverified-download."
            )
        zpath = sc / "bookshelf.zip"
        urllib.request.urlretrieve("https://github.com/AndyHazz/bookshelf.koplugin/archive/refs/heads/master.zip", zpath)
        actual_sha = hashlib.sha256(zpath.read_bytes()).hexdigest().lower()
        if expected_sha and actual_sha != expected_sha:
            zpath.unlink(missing_ok=True)
            raise ValueError(f"bookshelf.zip SHA-256 mismatch: expected {expected_sha}, got {actual_sha}")
        ex.mkdir(parents=True, exist_ok=True)
        safe_extract_zip(zpath, ex)
    src = next(ex.iterdir())

    adb("shell", "am force-stop org.koreader.launcher && rm -rf /sdcard/koreader/plugins/bookshelf.koplugin")
    adb("shell", "if [ -d /sdcard/koreader/plugins/simpleui.koplugin ]; then mv /sdcard/koreader/plugins/simpleui.koplugin /sdcard/koreader/plugins/simpleui.koplugin.off; fi")
    adb("push", str(src), "/sdcard/koreader/plugins/bookshelf.koplugin")
    push_settings(debug_mode=False, debug_tier="auto")
    restart_koreader(7.5)
    adb("shell", "input tap 700 1500 && sleep 0.6")
    snap("c1_bookshelf_home")
    tap("top_menu", 1.0)
    tap("bookshelf_tools_tab", 1.0)
    tap("native_tools_next", 1.0)
    snap("c2_bookshelf_tools_entry")
    tap("native_bookgauge_row", 1.0)
    tap("submenu_row1", 2.0)
    snap("c3_bookshelf_bookgauge_open")
    # Close BookGauge, open Bookshelf's own tab (185, 55) -> Settings UI & Open Bookshelf
    adb("shell", "input tap 700 1765 && sleep 0.8")
    tap("top_menu", 1.0)
    adb("shell", "input tap 185 55 && sleep 1.0")
    snap("c1b_bookshelf_tab_menu")
    adb("shell", "input tap 300 760 && sleep 1.0")
    snap("c4_bookshelf_settings_ui")
    adb("shell", "input tap 700 1500 && sleep 0.6")
    tap("top_menu", 0.8)
    adb("shell", "input tap 185 55 && sleep 0.8 && input tap 300 155 && sleep 2.5")
    snap("c5_bookshelf_view_open")


def run_zip_install_suite() -> None:
    print("\n=== Suite D: Clean Release ZIP Package Install ===")
    import zipfile

    with tempfile.TemporaryDirectory() as td:
        td_path = Path(td)
        zpath = td_path / "bookgauge.koplugin.zip"
        files = ("_meta.lua", "bg_store.lua", "bg_meta.lua", "bg_enrich.lua", "main.lua", "LICENSE", "README.md", "CHANGELOG.md", "api_keys.example.lua")
        with zipfile.ZipFile(zpath, "w", zipfile.ZIP_DEFLATED) as zf:
            for f in files:
                zf.write(PLUGIN_LOCAL / f, f"bookgauge.koplugin/{f}")
        ex_dir = td_path / "extracted"
        ex_dir.mkdir(parents=True, exist_ok=True)
        safe_extract_zip(zpath, ex_dir)

        adb("shell", "am force-stop org.koreader.launcher && rm -rf /sdcard/koreader/plugins/bookshelf.koplugin /sdcard/koreader/plugins/bookgauge.koplugin")
        adb("shell", "if [ -d /sdcard/koreader/plugins/simpleui.koplugin.off ]; then mv /sdcard/koreader/plugins/simpleui.koplugin.off /sdcard/koreader/plugins/simpleui.koplugin; fi")
        adb("push", str(ex_dir / "bookgauge.koplugin"), PLUGIN_REMOTE)
        push_settings(debug_mode=False, debug_tier="auto")
        restart_koreader(7.5)
        tap("sui_library", 2.0)
        snap("d1_zip_install_verified")


def run_collections_suite() -> None:
    print("\n=== Suite E: Create Collection, Add Book, Browse Collections Tab ===")
    # Backup user's collection.lua on device
    adb("shell", "if [ -f /sdcard/koreader/settings/collection.lua ]; then cp /sdcard/koreader/settings/collection.lua /sdcard/koreader/settings/collection.lua.uxbak; fi")
    try:
        # 1. Create collection via Manage Collections UI
        adb("shell", "am force-stop org.koreader.launcher")
        push_settings(debug_mode=False, debug_tier="auto")
        restart_koreader(7.5)
        tap("top_menu", 1.0)
        # In SimpleUI Homescreen top menu, Tools tab (wrench) is at (605, 55)
        adb("shell", "input tap 605 55 && sleep 0.8")
        tap("native_tools_next", 0.8)
        tap("native_bookgauge_row", 1.0)
        tap("submenu_row5_manage_coll", 1.0)
        snap("e1_manage_collections_dialog")
        # Tap "+ Create New Collection" (top button in ButtonDialog at y=930), type "Cozy Picks", tap Create
        adb("shell", "input tap 700 930 && sleep 1.0 && input text Cozy%sPicks && sleep 0.5 && input keyevent KEYCODE_ENTER && sleep 1.2")
        snap("e2_collection_created")

        # 2. Switch Genre Source to collections & add a book via Hold Preview -> Add/Remove Collection
        adb("shell", "am force-stop org.koreader.launcher")
        with tempfile.NamedTemporaryFile("w", suffix=".lua", delete=False, encoding="utf-8", newline="\n") as f:
            f.write('-- /storage/emulated/0/koreader/settings/bookgauge.lua\nreturn {\n    ["debug_mode"] = false,\n    ["debug_tier"] = "auto",\n    ["genre_source"] = "collections",\n}\n')
            tmp = Path(f.name)
        adb("push", str(tmp), SETTINGS_REMOTE)
        tmp.unlink(missing_ok=True)
        restart_koreader(7.5)
        tap("sui_library", 2.0)
        # Currently 0 non-empty collections -> should fall back to Genres (not empty Collections!)
        snap("e3_empty_collections_fallback_genres")

        # Open Fantasy, hold first book, tap Add/Remove Collection (y=1425), tap "+ New Collection..."
        tap("tile_top_right", 1.5)
        hold("first_book_row", 900, 1.2)
        adb("shell", "input tap 1000 1425 && sleep 1.2")  # Add / Remove Collection button
        snap("e4_add_to_collection_picker")
        # Tap "+ To Be Read" (y=1010) to add A Master of Djinn, then Back -> Library to view Collections tab
        adb("shell", "input tap 700 1010 && sleep 1.2")
        snap("e5_added_to_collection")
        assert_remote_contains("/sdcard/koreader/settings/collection.lua", "Cozy Picks", "collection.lua has Cozy Picks")
        assert_remote_contains("/sdcard/koreader/settings/collection.lua", "Master of Djinn", "collection.lua has A Master of Djinn")
        adb("shell", "input tap 700 1000 && sleep 0.6 && input tap 140 75 && sleep 1.2")
        snap("e6_collections_tab_active")
    finally:
        adb("shell", "am force-stop org.koreader.launcher", check=False)
        adb("shell", "if [ -f /sdcard/koreader/settings/collection.lua.uxbak ]; then mv /sdcard/koreader/settings/collection.lua.uxbak /sdcard/koreader/settings/collection.lua; else rm -f /sdcard/koreader/settings/collection.lua; fi", check=False)


def run_tier_setup_suite() -> None:
    print("\n=== Suite F: Token Auto-Discovery & In-App Tier 2/3 Token Setup ===")
    # Backup any pre-existing hardcoversync.lua / assistant.lua / api_keys.lua on device
    adb("shell", "for f in hardcoversync.lua assistant.lua api_keys.lua; do if [ -f /sdcard/koreader/settings/$f ]; then cp /sdcard/koreader/settings/$f /sdcard/koreader/settings/$f.uxbak; fi; done")
    try:
        # 1. Path A: Pre-existing plugin config auto-discovery (NO tokens in bookgauge.lua!)
        adb("shell", "am force-stop org.koreader.launcher && rm -f /sdcard/koreader/settings/api_keys.lua")
        push_settings(debug_mode=False, debug_tier="auto")
        with tempfile.TemporaryDirectory() as td:
            hc_tmp = Path(td) / "hardcoversync.lua"
            hc_tmp.write_text('return { ["token"] = "hc_autodiscover_test" }\n', encoding="utf-8", newline="\n")
            ai_tmp = Path(td) / "assistant.lua"
            ai_tmp.write_text('return { ["provider_settings"] = { ["anthropic"] = { ["api_key"] = "claude_autodiscover_test" } } }\n', encoding="utf-8", newline="\n")
            adb("push", str(hc_tmp), "/sdcard/koreader/settings/hardcoversync.lua")
            adb("push", str(ai_tmp), "/sdcard/koreader/settings/assistant.lua")
        restart_koreader(7.5)
        tap("top_menu", 1.0)
        adb("shell", "input tap 605 55 && sleep 0.8")
        tap("native_tools_next", 0.8)
        tap("native_bookgauge_row", 1.0)
        tap("submenu_row6_tokens", 1.0)
        adb("shell", "input tap 300 400 && sleep 1.0")
        snap("f0_autodiscovery_detected")
        adb("shell", "input tap 700 1500 && sleep 0.6")

        # Remove dummy auto-discovery files before testing manual in-app entry
        adb("shell", "am force-stop org.koreader.launcher")
        adb("shell", "for f in hardcoversync.lua assistant.lua; do if [ -f /sdcard/koreader/settings/$f.uxbak ]; then mv /sdcard/koreader/settings/$f.uxbak /sdcard/koreader/settings/$f; else rm -f /sdcard/koreader/settings/$f; fi; done")
        push_settings(debug_mode=False, debug_tier="auto")
        restart_koreader(7.5)

        # 2. Path B: Manual in-app Set Hardcover Token (Tier 2) dialog
        tap("top_menu", 1.0)
        adb("shell", "input tap 605 55 && sleep 0.8")
        tap("native_tools_next", 0.8)
        tap("native_bookgauge_row", 1.0)
        tap("submenu_row6_tokens", 1.0)
        adb("shell", "input tap 300 185 && sleep 1.0")
        snap("f1_tier2_hardcover_token_dialog")
        adb("shell", "input text hcuxtesttoken && sleep 0.5 && input keyevent KEYCODE_ENTER && sleep 1.0")
        snap("f2_tier2_token_saved")
        assert_remote_contains(SETTINGS_REMOTE, "hcuxtesttoken", "bookgauge.lua persisted Hardcover token")
        adb("shell", "input tap 700 1500 && sleep 0.6")

        # 3. Path B: Manual in-app Set AI Provider & Key (Tier 3) dialog
        tap("top_menu", 1.0)
        adb("shell", "input tap 605 55 && sleep 0.8")
        tap("native_tools_next", 0.8)
        tap("native_bookgauge_row", 1.0)
        tap("submenu_row6_tokens", 1.0)
        adb("shell", "input tap 300 290 && sleep 1.0")
        snap("f3_tier3_ai_config_dialog")
        adb("shell", "input tap 380 860 && sleep 0.8")
        tap("top_menu", 1.0)
        adb("shell", "input tap 605 55 && sleep 0.8")
        tap("native_tools_next", 0.8)
        tap("native_bookgauge_row", 1.0)
        tap("submenu_row6_tokens", 1.0)
        adb("shell", "input tap 300 400 && sleep 1.0")
        snap("f4_credentials_status_after_setup")
    finally:
        adb("shell", "for f in hardcoversync.lua assistant.lua api_keys.lua; do if [ -f /sdcard/koreader/settings/$f.uxbak ]; then mv /sdcard/koreader/settings/$f.uxbak /sdcard/koreader/settings/$f; else rm -f /sdcard/koreader/settings/$f; fi; done")
        push_settings(debug_mode=False, debug_tier="auto")


def run_genre_source_suite() -> None:
    print("\n=== Suite G: Genre Source = Book Tags (Auto-Grouped Topics) ===")
    adb("shell", "am force-stop org.koreader.launcher")
    with tempfile.NamedTemporaryFile("w", suffix=".lua", delete=False, encoding="utf-8", newline="\n") as f:
        f.write('-- /storage/emulated/0/koreader/settings/bookgauge.lua\nreturn {\n    ["debug_mode"] = false,\n    ["debug_tier"] = "auto",\n    ["genre_source"] = "tags",\n}\n')
        tmp = Path(f.name)
    try:
        adb("push", str(tmp), SETTINGS_REMOTE)
    finally:
        tmp.unlink(missing_ok=True)
    restart_koreader(7.5)
    tap("sui_library", 2.0)
    snap("g1_genre_source_book_tags")


def run_unsynced_sync_suite() -> None:
    print("\n=== Suite H: Unsynced / Untagged Root Books Offline Wi-Fi Prompt & Sync (N) Badge ===")
    dummy_remote = "/sdcard/NOOK/_ux_unsynced_test.epub"
    try:
        # Create a minimal valid EPUB in root folder with NO genre/mood/pace tags
        with tempfile.TemporaryDirectory() as td:
            epub_path = Path(td) / "_ux_unsynced_test.epub"
            build_test_epub(epub_path, "UX Unsynced Root Book", "Test Author")
            adb("push", str(epub_path), dummy_remote)

        adb("shell", "am force-stop org.koreader.launcher")
        adb("shell", "svc wifi disable")
        push_settings(debug_mode=False, debug_tier="tier1")
        restart_koreader(7.5)
        tap("sui_library", 2.5)
        # Should show ConfirmBox: "N book(s) don't have synced Genre, Mood & Pace metadata yet. Enable Wi-Fi and sync now?"
        snap("h1_unsynced_offline_prompt")
        # Tap "Not Now" (left button on ConfirmBox at y=1245) and verify "Sync (N)" pill appears in footer
        adb("shell", "input tap 420 1245 && sleep 1.0")
        snap("h2_unsynced_footer_badge")
    finally:
        adb("shell", "svc wifi enable", check=False)
        adb("shell", f"rm -f {dummy_remote}", check=False)
        adb("shell", "am force-stop org.koreader.launcher", check=False)


def run_empty_and_flat_library_suite() -> None:
    print("\n=== Suite I: Empty Library & Flat-Folder Fallback ===")
    import zipfile

    empty_dir = "/sdcard/NOOK_UX_EMPTY"
    flat_dir = "/sdcard/NOOK_UX_FLAT"
    try:
        adb("shell", f"rm -rf {empty_dir} {flat_dir} && mkdir -p {empty_dir} {flat_dir}")
        # 1. Completely empty library -> should render empty-state message (no blank screen/crash)
        adb("shell", "am force-stop org.koreader.launcher")
        with tempfile.NamedTemporaryFile("w", suffix=".lua", delete=False, encoding="utf-8", newline="\n") as f:
            f.write(f'-- bookgauge.lua\nreturn {{\n    ["debug_mode"] = false,\n    ["debug_tier"] = "tier1",\n    ["books_root"] = "{empty_dir}",\n}}\n')
            tmp = Path(f.name)
        adb("push", str(tmp), SETTINGS_REMOTE)
        tmp.unlink(missing_ok=True)
        restart_koreader(7.5)
        tap("sui_library", 2.0)
        snap("i1_empty_library_state")

        # 2. Flat library with 2 untagged EPUBs -> should fall back to "All Books" tile
        with tempfile.TemporaryDirectory() as td:
            for idx in (1, 2):
                ep = Path(td) / f"flat_book_{idx}.epub"
                with zipfile.ZipFile(ep, "w", zipfile.ZIP_DEFLATED) as zf:
                    zf.writestr("mimetype", "application/epub+zip")
                    zf.writestr("META-INF/container.xml", '<?xml version="1.0"?><container version="1.0" xmlns="urn:oasis:names:tc:opendocument:xmlns:container"><rootfiles><rootfile full-path="content.opf" media-type="application/oebps-package+xml"/></rootfiles></container>')
                    zf.writestr("content.opf", f'<?xml version="1.0" encoding="utf-8"?><package xmlns="http://www.idpf.org/2007/opf" version="2.0"><metadata xmlns:dc="http://purl.org/dc/elements/1.1/"><dc:title>Flat Book {idx}</dc:title><dc:creator>Author {idx}</dc:creator></metadata><manifest><item id="c1" href="ch1.xhtml" media-type="application/xhtml+xml"/></manifest><spine><itemref idref="c1"/></spine></package>')
                    zf.writestr("ch1.xhtml", "<html xmlns='http://www.w3.org/1999/xhtml'><body><p>Test</p></body></html>")
                adb("push", str(ep), f"{flat_dir}/flat_book_{idx}.epub")

        adb("shell", "am force-stop org.koreader.launcher")
        with tempfile.NamedTemporaryFile("w", suffix=".lua", delete=False, encoding="utf-8", newline="\n") as f:
            f.write(f'-- bookgauge.lua\nreturn {{\n    ["debug_mode"] = false,\n    ["debug_tier"] = "tier1",\n    ["books_root"] = "{flat_dir}",\n    ["auto_sync_online"] = false,\n}}\n')
            tmp = Path(f.name)
        adb("push", str(tmp), SETTINGS_REMOTE)
        tmp.unlink(missing_ok=True)
        restart_koreader(7.5)
        tap("sui_library", 2.0)
        snap("i2_flat_library_fallback")
    finally:
        adb("shell", f"rm -rf {empty_dir} {flat_dir}")
        push_settings(debug_mode=False, debug_tier="auto")


def run_live_wifi_sync_suite() -> None:
    print("\n=== Suite J: Live Tier 1 Open Library Wi-Fi Sync (Trapper Progress) ===")
    ol_dir = "/sdcard/NOOK_UX_OL"
    cache_remote = "/sdcard/koreader/settings/bookgauge_cache.lua"
    adb("shell", f"if [ -f {cache_remote} ]; then cp {cache_remote} {cache_remote}.uxbak; fi", check=False)
    adb("shell", "for f in hardcoversync.lua assistant.lua api_keys.lua; do if [ -f /sdcard/koreader/settings/$f ]; then cp /sdcard/koreader/settings/$f /sdcard/koreader/settings/$f.uxbak; fi; done", check=False)
    try:
        adb("shell", f"rm -rf {ol_dir} && mkdir -p {ol_dir}")
        with tempfile.TemporaryDirectory() as td:
            ep = Path(td) / "Dune.epub"
            build_test_epub(ep, "Dune", "Frank Herbert")
            adb("push", str(ep), f"{ol_dir}/Dune.epub")

            bg_cfg = Path(td) / "bookgauge.lua"
            bg_cfg.write_text(
                f'-- bookgauge.lua\nreturn {{\n    ["debug_mode"] = false,\n    ["debug_tier"] = "tier1",\n    ["books_root"] = "{ol_dir}",\n    ["auto_sync_online"] = false,\n}}\n',
                encoding="utf-8",
                newline="\n",
            )
            adb("push", str(bg_cfg), SETTINGS_REMOTE)

        adb("shell", f"am force-stop org.koreader.launcher && rm -f /sdcard/koreader/settings/hardcoversync.lua /sdcard/koreader/settings/assistant.lua /sdcard/koreader/settings/api_keys.lua {cache_remote} && svc wifi enable")
        restart_koreader(7.5)
        # Trigger manual Sync Metadata over Wi-Fi from Tools -> Book Mood Browser -> row 3
        tap("top_menu", 1.0)
        adb("shell", "input tap 605 55 && sleep 0.8")
        tap("native_tools_next", 0.8)
        tap("native_bookgauge_row", 1.0)
        tap("submenu_row3_sync", 0.2)
        for _ in range(12):
            time.sleep(2.0)
            chk = adb("shell", f"cat {cache_remote} 2>/dev/null || true", check=False).stdout
            if "Dune.epub" in chk:
                time.sleep(1.5)
                break
        snap("j1_live_wifi_sync_summary")
        assert_remote_contains(cache_remote, "Dune.epub", "bookgauge_cache.lua populated for Dune")
        assert_remote_contains(cache_remote, '["tier"] = "tier1"', "Open Library live sync wrote tier=tier1")
        assert_remote_contains(cache_remote, '["source"] = "openlibrary"', "Open Library live sync wrote source=openlibrary")
    finally:
        adb("shell", f"rm -rf {ol_dir}", check=False)
        adb("shell", "for f in hardcoversync.lua assistant.lua api_keys.lua; do if [ -f /sdcard/koreader/settings/$f.uxbak ]; then mv /sdcard/koreader/settings/$f.uxbak /sdcard/koreader/settings/$f; else rm -f /sdcard/koreader/settings/$f; fi; done", check=False)
        adb("shell", f"if [ -f {cache_remote}.uxbak ]; then mv {cache_remote}.uxbak {cache_remote}; else rm -f {cache_remote}; fi", check=False)
        push_settings(debug_mode=False, debug_tier="auto")


def run_core_navigation_suite() -> None:
    print("\n=== Suite K: Sub-Genres, SpinWidget Page Jump, Unread Toggle, Reader Handoff ===")
    adb("shell", "am force-stop org.koreader.launcher")
    push_settings(debug_mode=False, debug_tier="tier3")
    restart_koreader(7.5)
    tap("sui_library", 2.0)
    # Tap Non-Fiction (top-left tile under default Book Tags, has 6 automatic sub-genres)
    adb("shell", "input tap 350 420 && sleep 1.5")
    snap("k1_subgenre_grid")
    # Tap first sub-genre (top-left tile)
    adb("shell", "input tap 350 420 && sleep 1.5")
    snap("k2_subgenre_books")
    # Toggle Unread filter in footer
    tap("footer_unread_btn", 1.2)
    snap("k3_unread_filter_toggled")
    # Toggle back to All, go back to Genres, open Fantasy (middle-left, 4 books = 2 pages)
    tap("footer_unread_btn", 1.0)
    adb("shell", "input tap 140 75 && sleep 1.0 && input tap 140 75 && sleep 1.0")
    adb("shell", "input tap 350 920 && sleep 1.5")
    adb("shell", "input tap 565 1765 && sleep 1.0")
    snap("k4_spinwidget_page_jump")
    # Dismiss SpinWidget (Cancel at 450, 1180) and tap first book row to launch ReaderUI
    adb("shell", "input tap 450 1180 && sleep 0.8")
    tap("first_book_row", 3.0)
    snap("k5_reader_opened_from_bookgauge")


def run_collections_crud_and_stale_suite() -> None:
    print("\n=== Suite L: Delete Collection ConfirmBox & Stale Collection Path Fallback ===")
    adb("shell", "if [ -f /sdcard/koreader/settings/collection.lua ]; then cp /sdcard/koreader/settings/collection.lua /sdcard/koreader/settings/collection.lua.uxbak; fi")
    try:
        # 1. Seed collection.lua with a stale (deleted) file path + genre_source="collections"
        adb("shell", "am force-stop org.koreader.launcher")
        with tempfile.TemporaryDirectory() as td:
            c_tmp = Path(td) / "collection.lua"
            c_tmp.write_text(
                'return {\n'
                '    ["Stale Shelf"] = {\n'
                '        [1] = { ["file"] = "/storage/emulated/0/NOOK/does_not_exist.epub", ["order"] = 1 },\n'
                '        ["settings"] = { ["order"] = 2 },\n'
                '    },\n'
                '    ["favorites"] = { ["settings"] = { ["order"] = 1 } },\n'
                '}\n',
                encoding="utf-8",
                newline="\n",
            )
            adb("push", str(c_tmp), "/sdcard/koreader/settings/collection.lua")
            s_tmp = Path(td) / "bookgauge.lua"
            s_tmp.write_text('return {\n    ["debug_mode"] = false,\n    ["debug_tier"] = "auto",\n    ["genre_source"] = "collections",\n}\n', encoding="utf-8", newline="\n")
            adb("push", str(s_tmp), SETTINGS_REMOTE)
        restart_koreader(7.5)
        tap("sui_library", 2.0)
        # Stale-only collection must fall back to Genres (never blank screen!)
        snap("l1_stale_collection_fallback")

        # 2. Open Manage Collections -> Delete 'Stale Shelf' -> verify ConfirmBox appears
        adb("shell", "input tap 700 1765 && sleep 0.8")  # Close BookGauge
        tap("top_menu", 1.0)
        adb("shell", "input tap 605 55 && sleep 0.8")
        tap("native_tools_next", 0.8)
        tap("native_bookgauge_row", 1.0)
        tap("submenu_row5_manage_coll", 1.0)
        # Row 2 in Manage Collections is "Delete 'Stale Shelf' (1)" (~y=1035)
        adb("shell", "input tap 700 1035 && sleep 1.0")
        snap("l2_delete_collection_confirmbox")
    finally:
        adb("shell", "am force-stop org.koreader.launcher")
        adb("shell", "if [ -f /sdcard/koreader/settings/collection.lua.uxbak ]; then mv /sdcard/koreader/settings/collection.lua.uxbak /sdcard/koreader/settings/collection.lua; else rm -f /sdcard/koreader/settings/collection.lua; fi")
        push_settings(debug_mode=False, debug_tier="auto")


def run_authors_and_reading_tabs_suite() -> None:
    print("\n=== Suite M: Authors (List/A-Z & Grid Toggle), Search, Sort & Reading Tab ===")
    adb("shell", "am force-stop org.koreader.launcher")
    push_settings(debug_mode=False, debug_tier="tier3")
    restart_koreader(7.5)
    tap("sui_library", 2.0)
    # Tap Authors tab (~820, 75) -> defaults to List View (A-Z if >36 authors)
    adb("shell", "input tap 820 75 && sleep 1.5")
    snap("m1_authors_tab")
    # Tap Reading tab (~1020, 75) -> verifies progress % on author line + Search/Sort buttons in footer
    adb("shell", "input tap 1020 75 && sleep 1.5")
    snap("m2_reading_tab")
    # Tap Sort button on Reading BookCardsScreen (11 books > 6) to verify Sort Picker dialog
    adb("shell", "input tap 980 1765 && sleep 1.0")
    snap("m3_sort_or_search_control")


def run_series_and_tabs_suite() -> None:
    print("\n=== Suite N: Series Grouping (Nested / Flat / Sub-Series), Inline Badges, View Series & More Tab Overflow ===")
    import zipfile

    ep1_remote = "/sdcard/NOOK/Fantasy/_ux_series_arc1.epub"
    ep2_remote = "/sdcard/NOOK/Fantasy/_ux_series_arc2.epub"
    ep3_remote = "/sdcard/NOOK/Fantasy/_ux_series_arc3.epub"
    try:
        # Push 3 books across 2 sub-series ("Arc Alpha" #2/#1 and "Arc Beta" #1) in "Test Chronicles"
        # to verify: (1) nested Series -> Sub-Series + All drill-down, (2) flat publication order,
        # and (3) subseries top-level reading arcs!
        with tempfile.TemporaryDirectory() as td:
            specs = [
                (ep2_remote, "A Rogue Protocol", "Martha Wells", "Test Chronicles.Arc Alpha", "2"),
                (ep1_remote, "Z All Systems Red", "Martha Wells", "Test Chronicles.Arc Alpha", "1"),
                (ep3_remote, "Exit Strategy", "Martha Wells", "Test Chronicles.Arc Beta", "1"),
            ]
            for remote, title, author, series, s_idx in specs:
                ep = Path(td) / Path(remote).name
                with zipfile.ZipFile(ep, "w", zipfile.ZIP_DEFLATED) as zf:
                    zf.writestr("mimetype", "application/epub+zip")
                    zf.writestr("META-INF/container.xml", '<?xml version="1.0"?><container version="1.0" xmlns="urn:oasis:names:tc:opendocument:xmlns:container"><rootfiles><rootfile full-path="content.opf" media-type="application/oebps-package+xml"/></rootfiles></container>')
                    zf.writestr(
                        "content.opf",
                        '<?xml version="1.0" encoding="utf-8"?><package xmlns="http://www.idpf.org/2007/opf" version="2.0">'
                        '<metadata xmlns:dc="http://purl.org/dc/elements/1.1/">'
                        f'<dc:title>{title}</dc:title><dc:creator>{author}</dc:creator>'
                        '<dc:subject>Pace: Fast Pace</dc:subject>'
                        '<dc:subject>Effort to Read: 1/5 (Quick &amp; Breezy)</dc:subject>'
                        '<dc:subject>Snarky AI</dc:subject><dc:subject>Action</dc:subject><dc:subject>Sci-Fi</dc:subject>'
                        '<dc:description>Mood: Witty and brisk sci-fi adventure. Pacing: Fast Pace</dc:description>'
                        f'<meta name="calibre:series" content="{series}"/>'
                        f'<meta name="calibre:series_index" content="{s_idx}"/>'
                        '</metadata><manifest><item id="c1" href="ch1.xhtml" media-type="application/xhtml+xml"/></manifest>'
                        '<spine><itemref idref="c1"/></spine></package>',
                    )
                    zf.writestr("ch1.xhtml", "<html xmlns='http://www.w3.org/1999/xhtml'><body><p>Series test</p></body></html>")
                adb("push", str(ep), remote)

        def push_series_settings(series_mode: str) -> None:
            adb("shell", "am force-stop org.koreader.launcher")
            with tempfile.NamedTemporaryFile("w", suffix=".lua", delete=False, encoding="utf-8", newline="\n") as f:
                f.write(
                    '-- bookgauge.lua\nreturn {\n'
                    '    ["debug_mode"] = false,\n'
                    '    ["debug_tier"] = "tier3",\n'
                    '    ["auto_sync_online"] = false,\n'
                    f'    ["series_mode"] = "{series_mode}",\n'
                    '    ["visible_tabs"] = {\n'
                    '        ["series"] = true,\n'
                    '        ["length"] = true,\n'
                    '    },\n'
                    '}\n'
                )
                tmp = Path(f.name)
            adb("push", str(tmp), SETTINGS_REMOTE)
            tmp.unlink(missing_ok=True)

        # --- Mode 1: Nested (Default: Series -> Sub-Series + All) ---
        push_series_settings("nested")
        restart_koreader(7.5)
        tap("sui_library", 2.0)
        # 1. Verify top bar shows "Genres  Series  Effort  Pace  More ▾" (no clipping!)
        snap("n1_tabs_more_overflow")
        # 2. Tap "More ▾" (980, 75) to verify overflow ButtonDialog
        adb("shell", "input tap 980 75 && sleep 1.0")
        snap("n2_more_views_dialog")
        # Dismiss More dialog, tap "Series" tab (580, 75)
        adb("shell", "input tap 700 1500 && sleep 0.6 && input tap 580 75 && sleep 1.8")
        snap("n3_series_grid_nested")
        # 3. Tap "Test Chronicles" (top-right tile at 1020, 420 since Discworld has 5 books at top-left)
        #    -> opens Sub-Series grid (All Test Chronicles + Arc Alpha + Arc Beta)
        adb("shell", "input tap 1020 420 && sleep 1.5")
        snap("n4_series_nested_subgrid")
        # 4. Tap "Arc Alpha" (top-right tile, 1020, 420) -> verify #1 BEFORE #2 with [Test Chronicles #1 · Arc Alpha #1]
        adb("shell", "input tap 1020 420 && sleep 1.5")
        snap("n5_series_arc_ordered_books")
        # 5. Hold first book row -> verify Series line & "View Series (3)" button
        hold("first_book_row", 900, 1.2)
        snap("n6_series_hold_preview")

        # --- Mode 2: Flat (Publication Order Only) ---
        push_series_settings("flat")
        restart_koreader(7.5)
        tap("sui_library", 2.0)
        adb("shell", "input tap 580 75 && sleep 1.8")
        # Tap "Test Chronicles" (top-right tile) -> goes directly to ordered books (no sub-series grid)
        adb("shell", "input tap 1020 420 && sleep 1.5")
        snap("n7_series_flat_mode")

        # --- Mode 3: Sub-Series (Reading Arcs Top-Level) ---
        push_series_settings("subseries")
        restart_koreader(7.5)
        tap("sui_library", 2.0)
        adb("shell", "input tap 580 75 && sleep 1.8")
        snap("n8_series_subseries_toplevel")
    finally:
        adb("shell", f"rm -f {ep1_remote} {ep2_remote} {ep3_remote}")
        push_settings(debug_mode=False, debug_tier="auto")


def run_hardcover_sync_suite() -> None:
    print("\n=== Suite O: Hardcover Token Auto-Discovery & Live GraphQL Routing ===")
    hc_dir = "/sdcard/NOOK_UX_HC"
    cache_remote = "/sdcard/koreader/settings/bookgauge_cache.lua"
    live_tok = os.environ.get("BOOKGAUGE_TEST_HARDCOVER_TOKEN", "").strip()
    test_tok = live_tok or "hc_ux_invalid_test_token"

    adb("shell", f"if [ -f {cache_remote} ]; then cp {cache_remote} {cache_remote}.uxbak; fi", check=False)
    adb("shell", "for f in hardcoversync.lua assistant.lua api_keys.lua; do if [ -f /sdcard/koreader/settings/$f ]; then cp /sdcard/koreader/settings/$f /sdcard/koreader/settings/$f.uxbak; fi; done", check=False)
    try:
        adb("shell", f"rm -rf {hc_dir} && mkdir -p {hc_dir}")
        with tempfile.TemporaryDirectory() as td:
            ep = Path(td) / "dune_hc_test.epub"
            build_test_epub(ep, "Dune", "Frank Herbert")
            adb("push", str(ep), f"{hc_dir}/dune_hc_test.epub")

            hc_cfg = Path(td) / "hardcoversync.lua"
            hc_cfg.write_text(f'return {{\n    ["api_key"] = "{lua_escape(test_tok)}",\n}}\n', encoding="utf-8", newline="\n")
            adb("push", str(hc_cfg), "/sdcard/koreader/settings/hardcoversync.lua")

            bg_cfg = Path(td) / "bookgauge.lua"
            bg_cfg.write_text(
                f'return {{\n    ["debug_mode"] = false,\n    ["debug_tier"] = "auto",\n    ["books_root"] = "{hc_dir}",\n    ["auto_sync_online"] = false,\n}}\n',
                encoding="utf-8",
                newline="\n",
            )
            adb("push", str(bg_cfg), SETTINGS_REMOTE)

        adb("shell", f"am force-stop org.koreader.launcher && rm -f /sdcard/koreader/settings/assistant.lua /sdcard/koreader/settings/api_keys.lua {cache_remote} && svc wifi enable")
        restart_koreader(7.5)
        # Trigger Sync Metadata over Wi-Fi from Tools -> Book Mood Browser -> row 3
        tap("top_menu", 1.0)
        adb("shell", "input tap 605 55 && sleep 0.8")
        tap("native_tools_next", 0.8)
        tap("native_bookgauge_row", 1.0)
        tap("submenu_row3_sync", 0.2)
        for _ in range(12):
            time.sleep(2.0)
            chk = adb("shell", f"cat {cache_remote} 2>/dev/null || true", check=False).stdout
            if '["source"] = "hardcover"' in chk:
                time.sleep(1.5)
                break
        snap("o1_hardcover_sync_result")

        if live_tok:
            assert_remote_contains(cache_remote, '["source"] = "hardcover"', "Hardcover live sync wrote source=hardcover")
            assert_remote_contains(cache_remote, '["tier"] = "tier2"', "Hardcover live sync wrote tier=tier2")
            assert_remote_contains(cache_remote, '["series"] =', "Hardcover live sync populated series for Dune")
            assert_remote_contains(cache_remote, '["series_index"] =', "Hardcover live sync populated series_index for Dune")
        else:
            # With invalid token, must NOT silently fall back to Open Library
            content = adb("shell", f"cat {cache_remote} 2>/dev/null || true", check=False).stdout
            if "openlibrary" in content:
                raise AssertionError("Hardcover token unexpectedly fell back silently to openlibrary!")
            print("  [ASSERT] Hardcover routing verified (did not silently fall back to Open Library)")
    finally:
        adb("shell", f"rm -rf {hc_dir}", check=False)
        adb("shell", "for f in hardcoversync.lua assistant.lua api_keys.lua; do if [ -f /sdcard/koreader/settings/$f.uxbak ]; then mv /sdcard/koreader/settings/$f.uxbak /sdcard/koreader/settings/$f; else rm -f /sdcard/koreader/settings/$f; fi; done", check=False)
        adb("shell", f"if [ -f {cache_remote}.uxbak ]; then mv {cache_remote}.uxbak {cache_remote}; else rm -f {cache_remote}; fi", check=False)
        push_settings(debug_mode=False, debug_tier="auto")


def load_local_test_env() -> None:
    """Load optional local test keys from c:\\Projects\\koreader\\.env.test without ever printing them."""
    env_file = REPO_ROOT / ".env.test"
    if not env_file.exists():
        env_file = REPO_ROOT.parent.parent / ".env.test"
    if not env_file.exists():
        return
    for raw in env_file.read_text(encoding="utf-8", errors="ignore").splitlines():
        line = raw.strip()
        if not line or line.startswith("#") or "=" not in line:
            continue
        k, v = line.split("=", 1)
        k, v = k.strip(), v.strip().strip('"').strip("'")
        if k and v and not os.environ.get(k):
            os.environ[k] = v


def run_ai_live_sync_suite() -> None:
    print("\n=== Suite P: Live Tier 3 AI Sync (Gemini / OpenAI / Claude via assistant.lua) ===")
    providers = [
        ("gemini", "BOOKGAUGE_TEST_GEMINI_KEY"),
        ("openai", "BOOKGAUGE_TEST_OPENAI_KEY"),
        ("anthropic", "BOOKGAUGE_TEST_CLAUDE_KEY"),
    ]
    configured = [(p, os.environ.get(env_k, "").strip()) for p, env_k in providers if os.environ.get(env_k, "").strip()]
    if not configured:
        print("  [SKIP] No AI keys set in .env.test or environment (set BOOKGAUGE_TEST_GEMINI_KEY / OPENAI / CLAUDE).")
        return

    ai_dir = "/sdcard/NOOK_UX_AI"
    cache_remote = "/sdcard/koreader/settings/bookgauge_cache.lua"
    adb("shell", f"if [ -f {cache_remote} ]; then cp {cache_remote} {cache_remote}.uxbak; fi", check=False)
    adb("shell", "for f in hardcoversync.lua assistant.lua api_keys.lua; do if [ -f /sdcard/koreader/settings/$f ]; then cp /sdcard/koreader/settings/$f /sdcard/koreader/settings/$f.uxbak; fi; done", check=False)
    try:
        adb("shell", f"rm -rf {ai_dir} && mkdir -p {ai_dir}")
        with tempfile.TemporaryDirectory() as td:
            ep = Path(td) / "dune_ai_test.epub"
            build_test_epub(ep, "Dune", "Frank Herbert")
            adb("push", str(ep), f"{ai_dir}/dune_ai_test.epub")

            bg_cfg = Path(td) / "bookgauge.lua"
            bg_cfg.write_text(
                f'return {{\n    ["debug_mode"] = false,\n    ["debug_tier"] = "auto",\n    ["books_root"] = "{ai_dir}",\n    ["auto_sync_online"] = false,\n}}\n',
                encoding="utf-8",
                newline="\n",
            )
            adb("push", str(bg_cfg), SETTINGS_REMOTE)

            failures = []
            for prov, api_key in configured:
                print(f"  -> Testing live Tier 3 provider: {prov}")
                asst_cfg = Path(td) / f"assistant_{prov}.lua"
                asst_cfg.write_text(
                    'return {\n'
                    '    ["provider_settings"] = {\n'
                    f'        ["{lua_escape(prov)}"] = {{\n'
                    f'            ["api_key"] = "{lua_escape(api_key)}",\n'
                    '            ["default"] = true,\n'
                    '        },\n'
                    '    },\n'
                    '}\n',
                    encoding="utf-8",
                    newline="\n",
                )
                adb("push", str(asst_cfg), "/sdcard/koreader/settings/assistant.lua")
                adb("shell", f"am force-stop org.koreader.launcher && rm -f /sdcard/koreader/settings/hardcoversync.lua /sdcard/koreader/settings/api_keys.lua {cache_remote} && svc wifi enable")
                restart_koreader(7.5)
                tap("top_menu", 1.0)
                adb("shell", "input tap 605 55 && sleep 0.8")
                tap("native_tools_next", 0.8)
                tap("native_bookgauge_row", 1.0)
                tap("submenu_row3_sync", 0.2)
                # Poll bookgauge_cache.lua up to 36s so fast providers finish quickly and fallback models don't flake
                for _ in range(18):
                    time.sleep(2.0)
                    chk = adb("shell", f"cat {cache_remote} 2>/dev/null || true", check=False).stdout
                    if '["tier"] = "tier3"' in chk:
                        time.sleep(1.5)
                        break
                snap(f"p_{prov}_live_sync_result")
                try:
                    assert_remote_contains(cache_remote, '["tier"] = "tier3"', f"{prov} wrote tier=tier3")
                    assert_remote_contains(cache_remote, f'["source"] = "ai:{prov}"', f"{prov} wrote source=ai:{prov}")
                    assert_remote_contains(cache_remote, '["effort"] =', f"{prov} populated effort")
                    assert_remote_contains(cache_remote, '["mood"] =', f"{prov} populated mood")
                    assert_remote_contains(cache_remote, '["series"] =', f"{prov} populated series")
                    assert_remote_contains(cache_remote, '["series_index"] =', f"{prov} populated series_index")
                except AssertionError as e:
                    print(f"  [FAIL] {prov}: {e}")
                    failures.append(f"{prov}: {e}")
            if failures:
                raise AssertionError("Suite P provider failure(s):\n  " + "\n  ".join(failures))
    finally:
        adb("shell", f"rm -rf {ai_dir}", check=False)
        adb("shell", "for f in hardcoversync.lua assistant.lua api_keys.lua; do if [ -f /sdcard/koreader/settings/$f.uxbak ]; then mv /sdcard/koreader/settings/$f.uxbak /sdcard/koreader/settings/$f; else rm -f /sdcard/koreader/settings/$f; fi; done", check=False)
        adb("shell", f"if [ -f {cache_remote}.uxbak ]; then mv {cache_remote}.uxbak {cache_remote}; else rm -f {cache_remote}; fi", check=False)
        push_settings(debug_mode=False, debug_tier="auto")


def restore_simpleui() -> None:
    print("\n=== Restoring SimpleUI & Local Debug Mode ===")
    adb("shell", "am force-stop org.koreader.launcher", check=False)
    adb("shell", "svc wifi enable", check=False)
    adb("shell", "rm -rf /sdcard/koreader/plugins/bookshelf.koplugin /sdcard/NOOK_UX_EMPTY /sdcard/NOOK_UX_FLAT /sdcard/NOOK/Fantasy/_ux_*.epub", check=False)
    adb("shell", "if [ -d /sdcard/koreader/plugins/simpleui.koplugin.off ]; then mv /sdcard/koreader/plugins/simpleui.koplugin.off /sdcard/koreader/plugins/simpleui.koplugin; fi", check=False)
    try:
        push_settings(debug_mode=True, debug_tier="auto")
    except Exception:
        pass
    adb("shell", "svc power stayon false", check=False)
    adb("shell", "monkey -p org.koreader.launcher -c android.intent.category.LAUNCHER 1", check=False)


def run_unread_filter_suite() -> None:
    print("\n=== Suite Q: All vs Unread Filter Toggle (Finished Book Hidden + Empty Unread State) ===")
    unread_dir = "/sdcard/NOOK_UX_UNREAD"
    try:
        adb("shell", f"rm -rf {unread_dir} && mkdir -p {unread_dir}/_ux_finished_book.sdr")
        with tempfile.TemporaryDirectory() as td:
            td_path = Path(td)
            fin_ep = td_path / "_ux_finished_book.epub"
            unr_ep = td_path / "_ux_unread_book.epub"
            build_test_epub(
                fin_ep,
                "Finished Test Book",
                "Test Author",
                subjects=["Pace: Fast Pace", "Effort to Read: 2/5 (Easy)", "Witty", "Action", "Sci-Fi"],
                description="Mood: Already finished this book. Pacing: Fast Pace",
            )
            build_test_epub(
                unr_ep,
                "Unread Test Book",
                "Test Author",
                subjects=["Pace: Steady Pace", "Effort to Read: 2/5 (Easy)", "Cozy", "Adventure", "Sci-Fi"],
                description="Mood: Still waiting to be read. Pacing: Steady Pace",
            )
            sdr_meta = td_path / "metadata.epub.lua"
            sdr_meta.write_text(
                'return {\n'
                '    ["percent_finished"] = 1,\n'
                '    ["summary"] = {\n'
                '        ["status"] = "complete",\n'
                '    },\n'
                '}\n',
                encoding="utf-8",
                newline="\n",
            )
            adb("push", str(fin_ep), f"{unread_dir}/_ux_finished_book.epub")
            adb("push", str(unr_ep), f"{unread_dir}/_ux_unread_book.epub")
            adb("push", str(sdr_meta), f"{unread_dir}/_ux_finished_book.sdr/metadata.epub.lua")

        def push_unread_cfg(hide_finished: bool) -> None:
            adb("shell", "am force-stop org.koreader.launcher")
            with tempfile.NamedTemporaryFile("w", suffix=".lua", delete=False, encoding="utf-8", newline="\n") as f:
                f.write(
                    "-- bookgauge.lua\nreturn {\n"
                    '    ["debug_mode"] = false,\n'
                    '    ["debug_tier"] = "tier3",\n'
                    f'    ["books_root"] = "{unread_dir}",\n'
                    '    ["auto_sync_online"] = false,\n'
                    f'    ["hide_finished"] = {str(hide_finished).lower()},\n'
                    "}\n"
                )
                tmp = Path(f.name)
            adb("push", str(tmp), SETTINGS_REMOTE)
            tmp.unlink(missing_ok=True)

        # 1. All mode (hide_finished = false): both Finished (✓ Read) and Unread books appear
        push_unread_cfg(hide_finished=False)
        restart_koreader(7.5)
        tap("sui_library", 2.0)
        snap("q1_all_mode_grid")
        adb("shell", "input tap 350 420 && sleep 1.5")
        snap("q2_all_mode_cards")

        # 2. Unread Only mode (hide_finished = true): Finished book hidden, only Unread book remains
        push_unread_cfg(hide_finished=True)
        restart_koreader(7.5)
        tap("sui_library", 2.0)
        snap("q3_unread_only_grid")
        adb("shell", "input tap 350 420 && sleep 1.5")
        snap("q4_unread_only_cards")

        # 3. All books finished + Unread Only mode -> clean "No unread books found." empty state
        adb("shell", f"rm -f {unread_dir}/_ux_unread_book.epub")
        push_unread_cfg(hide_finished=True)
        restart_koreader(7.5)
        tap("sui_library", 2.0)
        snap("q5_unread_empty_state")
    finally:
        adb("shell", f"rm -rf {unread_dir}", check=False)
        push_settings(debug_mode=False, debug_tier="auto")


SUITES = {
    "A": run_tier_suite,
    "B": run_native_suite,
    "C": run_bookshelf_suite,
    "D": run_zip_install_suite,
    "E": run_collections_suite,
    "F": run_tier_setup_suite,
    "G": run_genre_source_suite,
    "H": run_unsynced_sync_suite,
    "I": run_empty_and_flat_library_suite,
    "J": run_live_wifi_sync_suite,
    "K": run_core_navigation_suite,
    "L": run_collections_crud_and_stale_suite,
    "M": run_authors_and_reading_tabs_suite,
    "N": run_series_and_tabs_suite,
    "O": run_hardcover_sync_suite,
    "P": run_ai_live_sync_suite,
    "Q": run_unread_filter_suite,
}


def main() -> int:
    global ADB_SERIAL, OUT_DIR, BOOKSHELF_SHA256, ALLOW_UNVERIFIED_DOWNLOAD
    load_local_test_env()
    parser = argparse.ArgumentParser(description="Run BookGauge ADB UX verification suites (A-P).")
    parser.add_argument("--suites", default="ALL", help="Comma-separated suite letters (e.g. A,F,J,N) or ALL")
    parser.add_argument("--serial", default=None, help="Optional ADB device serial")
    parser.add_argument("--skip-deploy", action="store_true", help="Skip pushing local plugin files before running")
    parser.add_argument("--out-dir", default=str(OUT_DIR), help="Directory for captured screenshots")
    parser.add_argument("--bookshelf-sha256", default=None, help="Expected SHA-256 of bookshelf.koplugin archive for Suite C")
    parser.add_argument("--allow-unverified-download", action="store_true", help="Allow unverified remote archive download in Suite C")
    args = parser.parse_args()

    ADB_SERIAL = args.serial
    OUT_DIR = Path(args.out_dir)
    BOOKSHELF_SHA256 = args.bookshelf_sha256
    ALLOW_UNVERIFIED_DOWNLOAD = args.allow_unverified_download
    selected = list(SUITES.keys()) if args.suites.upper() == "ALL" else [s.strip().upper() for s in args.suites.split(",") if s.strip()]
    unknown = [s for s in selected if s not in SUITES]
    if unknown:
        print(f"Unknown suite(s): {unknown}. Valid: {', '.join(SUITES.keys())}")
        return 2

    devs = adb("devices").stdout
    if "\tdevice" not in devs:
        print("No ADB device detected. Connect your Nook via USB and re-run.")
        return 1

    try:
        adb("shell", "svc power stayon usb && input keyevent KEYCODE_WAKEUP", check=False)
        if not args.skip_deploy:
            deploy_plugin()
        for code in selected:
            SUITES[code]()
    finally:
        restore_simpleui()

    print(f"\nALL SELECTED UX SUITES ({', '.join(selected)}) PASSED! Screenshots: {OUT_DIR}")
    return 0


if __name__ == "__main__":
    sys.exit(main())
