#!/usr/bin/env python3
"""Automated ADB end-to-end UI test for bookgauge.koplugin on a connected Android e-reader (Nook 1404x1872)."""

from __future__ import annotations

import hashlib
import subprocess
import sys
import time
from pathlib import Path

PLUGIN_LOCAL = Path(__file__).resolve().parent.parent
PLUGIN_REMOTE = "/sdcard/koreader/plugins/bookgauge.koplugin"
OUT_DIR = Path(__file__).resolve().parent.parent / "test_artifacts"

# Screen coordinates for 1404x1872 Nook GlowLight / Android
COORDS = {
    "sui_library_tab": (160, 1750),
    "tab_genres": (390, 75),
    "tab_effort": (545, 75),
    "tab_pace": (675, 75),
    "tab_authors": (825, 75),
    "tab_reading": (1010, 75),
    "tile_top_right": (1020, 420),
    "btn_back": (140, 75),
}


def run_adb(*args: str, check: bool = True) -> subprocess.CompletedProcess[str]:
    return subprocess.run(["adb", *args], check=check, capture_output=True, text=True)


def tap(name: str, wait_s: float = 1.2) -> None:
    x, y = COORDS[name]
    run_adb("shell", f"input keyevent KEYCODE_WAKEUP && input tap {x} {y}")
    time.sleep(wait_s)


def capture(filename: str) -> tuple[Path, str, int]:
    OUT_DIR.mkdir(parents=True, exist_ok=True)
    local_path = OUT_DIR / filename
    run_adb("shell", "screencap -p /sdcard/_bg_test.png")
    run_adb("pull", "/sdcard/_bg_test.png", str(local_path))
    run_adb("shell", "rm -f /sdcard/_bg_test.png")
    data = local_path.read_bytes()
    return local_path, hashlib.sha256(data).hexdigest()[:12], len(data)


def check_no_errors() -> None:
    err = run_adb("shell", "cat /sdcard/koreader/bookgauge_err.txt 2>/dev/null", check=False).stdout.strip()
    if err:
        raise AssertionError(f"bookgauge_err.txt found on device:\n{err}")


def main() -> int:
    print("1. Pushing latest bookgauge.koplugin files...")
    for fname in ("_meta.lua", "bg_store.lua", "bg_meta.lua", "bg_enrich.lua", "main.lua"):
        run_adb("push", str(PLUGIN_LOCAL / fname), f"{PLUGIN_REMOTE}/{fname}")

    print("2. Waking screen, clearing old error logs & restarting KOReader...")
    run_adb("shell", "input keyevent KEYCODE_WAKEUP && rm -f /sdcard/koreader/bookgauge_err.txt /sdcard/koreader/crash.log")
    run_adb("shell", "am force-stop org.koreader.launcher && monkey -p org.koreader.launcher -c android.intent.category.LAUNCHER 1")
    time.sleep(5.0)

    steps = [
        ("genres", "sui_library_tab"),
        ("effort", "tab_effort"),
        ("pace", "tab_pace"),
        ("authors", "tab_authors"),
        ("reading", "tab_reading"),
        ("genres_return", "tab_genres"),
        ("fantasy_cards", "tile_top_right"),
    ]

    results: list[tuple[str, str, int]] = []
    prev_hash = None
    for label, target in steps:
        tap(target, wait_s=1.5)
        check_no_errors()
        _, digest, size = capture(f"{label}.png")
        changed = (digest != prev_hash)
        status = "PASS" if (size > 50_000 and changed) else "FAIL"
        print(f"  [{status}] {label:15s} -> {size:>7d} bytes (sha256={digest}, changed={changed})")
        if status != "PASS":
            return 1
        results.append((label, digest, size))
        prev_hash = digest

    print(f"\nALL {len(results)} ADB UI TESTS PASSED! Screenshots saved to {OUT_DIR}")
    return 0


if __name__ == "__main__":
    sys.exit(main())
