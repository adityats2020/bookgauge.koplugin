#!/usr/bin/env python3
"""
100% local scale, dependency-call & per-screen UX benchmark for bookgauge.koplugin (no ADB, no network).
Simulates the exact call graph of bg_meta.lua, bg_store.lua, bg_enrich.lua, and main.lua at N = 100..1000 books.
"""

from __future__ import annotations

import math
import random
import tempfile
import time
from collections import Counter
from pathlib import Path

GENRES = [
    ("Sci-Fi", ["Space Opera", "Cyberpunk", "Hard Sci-Fi", "Time Travel"]),
    ("Fantasy", ["Epic Fantasy", "Urban Fantasy", "Comic Fantasy", "Dark Academia"]),
    ("Mystery & Thriller", ["Psychological", "Procedural", "Espionage", "Noir"]),
    ("Non-Fiction", ["History & War", "Tech & Silicon Valley", "True Crime", "Science & Nature"]),
    ("Classics & Literary", ["Historical", "Family Saga", "Satire"]),
    ("Horror", ["Gothic", "Supernatural", "Cosmic Horror"]),
]
PACES = ["Fast Pace", "Medium-Fast Pace", "Steady Pace", "Slow-Burn"]
EFFORTS = [
    "1/5 (Quick & Breezy)",
    "2/5 (Easy Page-Turner)",
    "3/5 (Moderate Effort)",
    "4/5 (Heavy & Layered)",
    "5/5 (Academic & Dense)",
]
MOOD_POOL = [
    "Witty", "Atmospheric", "High-Stakes", "Cozy", "Mind-Bending", "Gritty",
    "Philosophical", "Found Family", "Political Intrigue", "Slow-Burn Dread",
    "Satirical", "Character-Driven", "Investigative", "Action-Packed",
    "Bittersweet", "Lush Worldbuilding", "Claustrophobic", "Hopepunk",
    "Forensic", "Nostalgic", "Darkly Funny", "Sweeping", "Urgent",
    "Cerebral", "Mythic", "Cynical", "Heartwarming", "Tense", "Whimsical",
    "Unsettling", "Melancholic", "Brisk", "Meticulous", "Playful",
]
SERIES_POOL = [
    ("Discworld", ["City Watch", "Witches", "Death", None]),
    ("The Cosmere", ["Mistborn", "Stormlight Archive", None]),
    ("Realm of the Elderlings", ["Farseer", "Liveship Traders", "Tawny Man"]),
    ("Murderbot Diaries", [None]),
    ("The Expanse", [None]),
    ("Culture", [None]),
    ("Vorkosigan Saga", [None]),
    ("Dune", [None]),
    ("Red Rising", [None]),
    ("First Law", [None]),
]


def serialize_lua_entry(path: str, entry: dict) -> str:
    lines = [f'        ["{path}"] = {{']
    for k, v in entry.items():
        if isinstance(v, list):
            items = ", ".join(f'"{x}"' for x in v)
            lines.append(f'            ["{k}"] = {{ {items} }},')
        elif isinstance(v, (int, float)):
            lines.append(f'            ["{k}"] = {v},')
        else:
            lines.append(f'            ["{k}"] = "{v}",')
    lines.append("        },")
    return "\n".join(lines)


def run_benchmark(n_books: int) -> None:
    rng = random.Random(42)
    first_names = [
        "Alice", "Ben", "Clara", "David", "Elena", "Frank", "Grace", "Hugo",
        "Iris", "Jon", "Kate", "Leo", "Maya", "Noah", "Olga", "Paul",
        "Quinn", "Rosa", "Sam", "Tara", "Uma", "Victor", "Wendy", "Xavier", "Yara", "Zane",
    ]
    last_names = [
        "Adams", "Brooks", "Chen", "Diaz", "Evans", "Foster", "Gupta", "Hayes",
        "Ivanov", "James", "Kim", "Lopez", "Miller", "Nair", "Okafor", "Patel",
        "Reed", "Silva", "Taylor", "Vargas", "Walsh", "Young", "Zhang", "Bauer",
    ]
    n_authors = min(len(first_names) * len(last_names), max(25, int(n_books * 0.45)))
    authors = [
        f"{first_names[i % len(first_names)]} {last_names[(i // len(first_names) + i * 3) % len(last_names)]}"
        for i in range(n_authors)
    ]

    books = []
    series_counters: dict[str, int] = {}
    sub_counters: dict[tuple[str, str], int] = {}
    mood_counts: Counter[str] = Counter()
    author_counts: Counter[str] = Counter()
    effort_counts: Counter[str] = Counter()
    pace_counts: Counter[str] = Counter()
    genre_counts: Counter[str] = Counter()
    standalone_count = 0
    opened_sidecar_count = 0  # ~30% of library has a .sdr sidecar file

    for i in range(1, n_books + 1):
        genre, subgenres = rng.choice(GENRES)
        subgenre = rng.choice(subgenres)
        author = authors[rng.randrange(n_authors)]
        pace = rng.choice(PACES)
        effort = rng.choice(EFFORTS)

        genre_counts[genre] += 1
        author_counts[author] += 1
        pace_counts[pace] += 1
        effort_counts[effort] += 1
        if i % 3 == 0:
            opened_sidecar_count += 1

        ser, subser, ser_idx, sub_idx = None, None, None, None
        if i % 3 == 0:
            ser, arcs = rng.choice(SERIES_POOL)
            series_counters[ser] = series_counters.get(ser, 0) + 1
            ser_idx = series_counters[ser]
            subser = rng.choice(arcs)
            if subser:
                sub_counters[(ser, subser)] = sub_counters.get((ser, subser), 0) + 1
                sub_idx = sub_counters[(ser, subser)]
        else:
            standalone_count += 1

        m1 = rng.choice(MOOD_POOL) if (i % 4 != 0) else f"Unique AI Vibe {i}"
        m2 = rng.choice(MOOD_POOL)
        m3 = rng.choice(MOOD_POOL)
        mood_counts[m1] += 1

        entry = {
            "tier": "tier3",
            "schema_ver": 2,
            "source": "ai:gemini",
            "genres": [genre, subgenre],
            "pacing": pace,
            "effort": effort,
            "pages": rng.randint(140, 820),
            "rating": round(rng.uniform(3.4, 4.8), 2),
            "themes": [m1, m2, m3],
            "mood": f"A {m1.lower()}, {m2.lower()} {subgenre.lower()} read with memorable characters.",
        }
        if ser:
            entry["series"] = ser
            entry["series_index"] = ser_idx
        if subser:
            entry["subseries"] = subser
            entry["subseries_index"] = sub_idx

        books.append((f"/books/{genre}/{subgenre}/book_{i:04d}.epub", entry))

    # --- 1. Exact Dependency Call Counts (Cold Open -> Genres + First Tab Switch to Effort/Authors) ---
    # Genres open:
    #   resolveActiveTier: getLibraryBooks(root) [1 walk] + detectLibraryTierCapabilities [5 parseBookMeta]
    #   getPendingSyncBooks: getLibraryBooks(root, true) [1 FULL extra walk!] + N getCachedEnrichment (N realpath)
    #   scanTagGenres: N getCachedEnrichment (N realpath)
    #   GenreGridScreen: 6 tiles * 3 covers = 18 BookInfoManager:getBookInfo(with_cover=true)
    # First switch to Effort/Authors/Series/Pace/Moods:
    #   N parseBookMeta -> N BookInfoManager:getBookInfo(false) + N realpath + N DocSettings:hasSidecarFile
    #                   + opened_sidecar_count * DocSettings:open()
    dep_lfs_walks_genres_open = 2  # resolveActiveTier + getPendingSyncBooks(force_rescan=true)
    dep_realpath_calls = (2 * n_books) + n_books  # Genres (2N) + first grouped tab (N)
    dep_sqlite_queries = n_books + 18  # N getBookInfo(false) + 18 visible cover thumbnails
    dep_docsettings_opens = opened_sidecar_count  # file read + Lua parse of metadata.epub.lua
    # Worst-case cold unindexed library (CoverBrowser hasn't scanned these EPUBs yet):
    # extractBookInfo() unzips EPUB + decodes cover image (~80-250ms/book on ARM e-ink)
    cold_unindexed_est_s = n_books * 0.12  # conservative 120ms/book

    # --- 2. Cache Flush Write Amplification ---
    entry_blobs = [serialize_lua_entry(p, e) for p, e in books]
    avg_entry_bytes = sum(len(b) for b in entry_blobs) / len(entry_blobs)
    final_cache_kb = (sum(len(b) for b in entry_blobs) + 40) / 1024.0
    per_book_flush_mb = (n_books * (n_books + 1) / 2 * avg_entry_bytes) / (1024 * 1024)
    batch_10_writes = sum(k * avg_entry_bytes for k in range(10, n_books + 1, 10))
    if n_books % 10 != 0:
        batch_10_writes += n_books * avg_entry_bytes
    batch_10_flush_mb = batch_10_writes / (1024 * 1024)

    # --- 3. External API Rate-Limit / Throttling Analysis ---
    # Open Library: ~20 RPM soft limit (100 req / 5 min)
    ol_min = n_books / 20.0
    # Hardcover: ~60 RPM limit
    hc_min = n_books / 60.0
    # Gemini Free Tier: 15 RPM limit (1 req/4s); with 8-book batching -> N/8 requests!
    gem_free_1_min = n_books / 15.0
    gem_free_8_calls = math.ceil(n_books / 8)
    gem_free_8_min = gem_free_8_calls / 15.0
    # Current PACE_DELAY = 0.35s + ~1.5s latency = ~32 RPM -> WILL throttle Gemini Free (15 RPM) & Open Library (20 RPM)!
    current_rpm = 60.0 / 1.85

    # --- 4. Per-Screen UX Metrics ---
    author_pages = math.ceil(len(author_counts) / 6)
    mood_tiles = len(mood_counts)
    mood_singletons = sum(1 for c in mood_counts.values() if c == 1)
    mood_pages = math.ceil(mood_tiles / 6)
    mood_pages_folded = math.ceil((mood_tiles - mood_singletons + 1) / 6)
    standalone_pages = math.ceil(standalone_count / 3)
    largest_effort_bucket = max(effort_counts.values())
    largest_effort_pages = math.ceil(largest_effort_bucket / 3)
    largest_pace_bucket = max(pace_counts.values())
    largest_pace_pages = math.ceil(largest_pace_bucket / 3)

    # Measure local filesystem walk
    with tempfile.TemporaryDirectory() as td:
        root = Path(td)
        for p, _ in books:
            full = root / Path(p.lstrip("/"))
            full.parent.mkdir(parents=True, exist_ok=True)
            full.write_bytes(b"PK\x03\x04mock")
        t0 = time.perf_counter()
        _ = list(root.rglob("*.epub"))
        fs_walk_ms = (time.perf_counter() - t0) * 1000

    print(f"\n==================== N = {n_books} BOOKS ====================")
    print("  [Local Dependencies: Cold Open + 1 Tab Switch]")
    print(f"    lfs.dir full tree walks       : {dep_lfs_walks_genres_open}x on Genres open alone ({fs_walk_ms:.1f}ms SSD; ~{fs_walk_ms*10:.0f}ms e-ink)")
    print(f"    ffiUtil.realpath() syscalls   : {dep_realpath_calls:,} calls")
    print(f"    BookInfoManager SQLite reads  : {dep_sqlite_queries:,} queries (if unindexed: ~{cold_unindexed_est_s:.0f}s UI freeze!)")
    print(f"    DocSettings:open() file reads : {dep_docsettings_opens:,} Lua sidecar parses")
    print(f"    bookgauge_cache.lua size/wear : {final_cache_kb:.1f} KB | per-book flush={per_book_flush_mb:.1f} MB vs batch-10={batch_10_flush_mb:.1f} MB")
    print("  [External API Throttling (current burst ~{:.0f} RPM)]".format(current_rpm))
    print(f"    Open Library (20 RPM soft)    : {n_books} reqs -> THROTTLED (~{ol_min:.1f}m at safe pace)")
    print(f"    Hardcover (60 RPM)            : {n_books} reqs -> OK (~{hc_min:.1f}m)")
    print(f"    Gemini Free (15 RPM)          : {n_books} reqs -> THROTTLED (~{gem_free_1_min:.1f}m) | 8/batch={gem_free_8_calls} reqs (~{gem_free_8_min:.1f}m)")
    print("  [Per-Screen UX Pagination]")
    print(f"    Genres Grid                   : {len(genre_counts)} tiles (1 page) -> clean")
    print(f"    Authors Grid (6/page)         : {len(author_counts)} tiles -> {author_pages} pages (no A-Z jump!)")
    print(f"    Moods Grid (6/page)           : {mood_tiles} tiles ({mood_singletons} singletons) -> {mood_pages} pages (folded -> {mood_pages_folded} pages)")
    print(f"    Series -> Standalone (3/page) : {standalone_count} books -> {standalone_pages} pages (no search/sort!)")
    print(f"    Effort -> Largest Bucket      : {largest_effort_bucket} books -> {largest_effort_pages} pages (3/page)")
    print(f"    Pace   -> Largest Bucket      : {largest_pace_bucket} books -> {largest_pace_pages} pages (3/page)")


def main() -> int:
    for n in (100, 300, 500, 1000):
        run_benchmark(n)
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
