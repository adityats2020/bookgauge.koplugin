"""Local 1,000-book scale & stress test for BookGauge grouping, filtering, sorting, and layout math."""

from __future__ import annotations

import random
import time
from dataclasses import dataclass

from tests.test_bookgauge_features import _py_normalize_author, _py_split_keywords
from tests.test_layout_standardization import DEVICE_PROFILES, simulate_book_cards_layout, simulate_genre_grid_layout


@dataclass
class SyntheticBook:
    path: str
    title: str
    authors: str
    keywords: str
    genre: str
    effort: str
    pace: str
    pages: int
    length_bucket: str
    reading_status: str
    percent_finished: int


GENRES = [
    "Fantasy", "Sci-Fi", "Non-Fiction", "Mystery & Thriller", "History",
    "Biography & Memoir", "Business & Tech", "Philosophy & Productivity",
    "Science & Nature", "Classics & Literary", "Horror", "True Crime",
]
PACES = ["Fast Pace", "Medium-Fast Pace", "Steady Pace", "Slow-Burn"]
EFFORTS = [
    "1/5 (Quick & Breezy)",
    "2/5 (Easy Page-Turner)",
    "3/5 (Idea-Heavy)",
    "4/5 (Layered Prose)",
    "5/5 (Academic & Dense)",
]
STATUSES = ["unread", "unread", "unread", "reading", "finished", "on_hold", "abandoned"]


def _generate_synthetic_library(n: int = 1000, seed: int = 42) -> list[SyntheticBook]:
    rng = random.Random(seed)
    first_names = ["Adrian", "Becky", "Cal", "Daniel", "Elena", "Frank", "Grace", "Hannah", "Isaac", "Julia",
                   "Ken", "Laura", "Marcus", "Nadia", "Oliver", "Patrick", "Quinn", "Robert", "Sarah", "Terry"]
    last_names = ["Agassi", "Bennett", "Chambers", "Crouch", "Dumas", "Evans", "Farrow", "Grann", "Islington",
                  "Keefe", "Krakauer", "Lalami", "Martine", "Newport", "Pratchett", "Sager", "Sheehan", "Suarez",
                  "Tchaikovsky", "Wells"]

    books: list[SyntheticBook] = []
    for i in range(n):
        fn = rng.choice(first_names)
        ln = rng.choice(last_names)
        # Mix "First Last", "Last, First", and trailing punctuation to stress normalization
        if i % 5 == 0:
            raw_author = f"{ln}, {fn}"
        elif i % 7 == 0:
            raw_author = f"{fn} {ln};"
        else:
            raw_author = f"{fn} {ln}"

        genre = GENRES[i % len(GENRES)]
        pace = PACES[i % len(PACES)]
        effort = EFFORTS[i % len(EFFORTS)]
        pages = rng.randint(110, 920)
        if pages < 200:
            lb = "Quick (<200p)"
        elif pages < 450:
            lb = "Medium (200–450p)"
        elif pages < 700:
            lb = "Long (450–700p)"
        else:
            lb = "Epic (700p+)"
        st = STATUSES[i % len(STATUSES)]
        pct = 100 if st == "finished" else (rng.randint(5, 92) if st in ("reading", "on_hold", "abandoned") else 0)
        ext = ".pdf" if (i % 10 == 0) else ".epub"
        kw = (
            f"Genre: {genre}\nPace: {pace}\nEffort to Read: {effort}\n"
            f"Mood: Engaging, atmospheric read #{i}\nTagA, TagB; TagC"
        )
        books.append(SyntheticBook(
            path=f"/sdcard/eBooks/book_{i:04d}{ext}",
            title=f"Synthetic Book Title {i:04d}",
            authors=raw_author,
            keywords=kw,
            genre=genre,
            effort=effort,
            pace=pace,
            pages=pages,
            length_bucket=lb,
            reading_status=st,
            percent_finished=pct,
        ))
    return books


def test_stress_1000_books_grouping_filtering_and_sorting() -> None:
    books = _generate_synthetic_library(1000)
    assert len(books) == 1000

    t0 = time.perf_counter()

    # 1. Keyword tokenization across all 1,000 EPUB + PDF books
    total_tokens = 0
    for b in books:
        toks = _py_split_keywords(b.keywords, b.path)
        assert len(toks) >= 4
        total_tokens += len(toks)

    # 2. Author normalization + grouping across 1,000 books
    author_buckets: dict[str, list[SyntheticBook]] = {}
    for b in books:
        norm = _py_normalize_author(b.authors)
        assert "," not in norm and not norm.endswith(";")
        author_buckets.setdefault(norm.lower(), []).append(b)
    assert 50 <= len(author_buckets) <= 400
    assert sum(len(v) for v in author_buckets.values()) == 1000

    # 3. Combined Mood Picker multi-filter query (Unread + Sci-Fi + Easy 1-2/5 + Quick/Medium)
    matches = [
        b for b in books
        if b.reading_status not in ("finished", "abandoned")
        and b.genre == "Sci-Fi"
        and int(b.effort[0]) <= 2
        and b.pages < 450
    ]
    assert len(matches) > 0

    # 4. Sort all 1,000 books across all 5 sort modes
    by_title = sorted(books, key=lambda b: b.title.lower())
    by_author = sorted(books, key=lambda b: (_py_normalize_author(b.authors).lower(), b.title.lower()))
    by_length = sorted(books, key=lambda b: (b.pages, b.title.lower()))
    by_effort = sorted(books, key=lambda b: (int(b.effort[0]), b.title.lower()))
    by_progress = sorted(books, key=lambda b: (-b.percent_finished, b.title.lower()))
    assert by_length[0].pages <= by_length[-1].pages
    assert int(by_effort[0].effort[0]) <= int(by_effort[-1].effort[0])
    assert by_progress[0].percent_finished >= by_progress[-1].percent_finished
    assert len(by_title) == len(by_author) == 1000

    # 5. Pagination math for 1,000 books across all 8 device profiles (no division by zero or overflow)
    for dev in DEVICE_PROFILES:
        cards = simulate_book_cards_layout(dev, has_switcher=True, has_banner=True)
        grid = simulate_genre_grid_layout(dev)
        card_pages = (1000 + int(cards["per_page"]) - 1) // int(cards["per_page"])
        genre_pages = (len(GENRES) + int(grid["per_page"]) - 1) // int(grid["per_page"])
        assert card_pages >= 160
        assert 1 <= genre_pages <= 3

    elapsed_ms = (time.perf_counter() - t0) * 1000.0
    assert elapsed_ms < 500.0, f"1,000-book stress test exceeded 500ms budget ({elapsed_ms:.1f}ms)"


def test_stress_1000_books_first_time_sync_pipeline() -> None:
    """Simulate a 1,000-book first-time sync across AI, Hardcover, and Open Library with negative caching & priority."""
    books = _generate_synthetic_library(1000, seed=99)
    recent_paths = {books[950].path: 1, books[880].path: 2, books[500].path: 3}

    # 1. Priority ordering: Recent/Reading (1) -> Unread (2) -> Finished/DNF (3)
    def priority_key(idx_book: tuple[int, SyntheticBook]) -> tuple[int, int, int]:
        idx, b = idx_book
        if b.path in recent_paths or b.reading_status == "reading":
            prio = 1
        elif b.reading_status in ("finished", "abandoned"):
            prio = 3
        else:
            prio = 2
        return (prio, recent_paths.get(b.path, 999999), idx)

    ordered = [b for _, b in sorted(enumerate(books), key=priority_key)]
    assert ordered[0].path == books[950].path
    assert ordered[1].path == books[880].path
    assert ordered[2].path == books[500].path
    # All finished/abandoned books (not in recent) must come strictly after unread books
    seen_prio3 = False
    for b in ordered:
        is_p3 = (b.path not in recent_paths) and (b.reading_status in ("finished", "abandoned"))
        if is_p3:
            seen_prio3 = True
        else:
            assert not seen_prio3, "Priority 1/2 book appeared after Priority 3 (finished/DNF) book!"

    # 2. Simulate Hardcover aliased batching (6 books/call) + 8% permanent misses -> negative cache
    HC_BATCH_SIZE = 6
    cache: dict[str, dict] = {}
    hc_requests = 0
    hc_flushes = 0
    now = 1800000000
    for i in range(0, len(ordered), HC_BATCH_SIZE):
        batch = ordered[i : i + HC_BATCH_SIZE]
        hc_requests += 1
        for j, b in enumerate(batch):
            if (i + j) % 12 == 0:  # ~8% permanent "No Hardcover match"
                cache[b.path] = {"tier": "tier2", "not_found": True, "checked_at": now}
            else:
                cache[b.path] = {"tier": "tier2", "schema_ver": 2, "pacing": b.pace}
        hc_flushes += 1

    assert hc_requests == 167  # 6x reduction vs 1,000 single-book requests
    assert hc_flushes == 167   # 6x less flash wear on e-ink

    # 3. Re-sync 1 day later: 0 pending books (both hits AND fresh 30-day negative cache entries are skipped)
    NEG_TTL = 30 * 86400
    later = now + 86400
    pending_next_day = [
        b for b in ordered
        if not (
            (b.path in cache and not cache[b.path].get("not_found"))
            or (b.path in cache and cache[b.path].get("not_found") and (later - cache[b.path]["checked_at"]) < NEG_TTL)
        )
    ]
    assert len(pending_next_day) == 0

    # 4. Re-sync 31 days later: only the ~8% expired negative-cache entries are retried
    after_ttl = now + 31 * 86400
    pending_after_ttl = [
        b for b in ordered
        if not (
            (b.path in cache and not cache[b.path].get("not_found"))
            or (b.path in cache and cache[b.path].get("not_found") and (after_ttl - cache[b.path]["checked_at"]) < NEG_TTL)
        )
    ]
    assert 80 <= len(pending_after_ttl) <= 90

    # 5. Simulate AI batching (8 books/call) -> 125 requests for 1,000 books
    ai_requests = (len(ordered) + 7) // 8
    assert ai_requests == 125
