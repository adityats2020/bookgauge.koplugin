"""Multi-device responsive layout invariant tests for BookGauge (no physical devices required)."""

from __future__ import annotations

import math
from dataclasses import dataclass

import pytest


@dataclass(frozen=True)
class DeviceProfile:
    name: str
    width: int
    height: int
    dpi: int

    def scale(self, dp: float) -> int:
        # Matches KOReader's Screen:scaleBySize(x) (~dpi / 160)
        return max(1, int(math.floor(dp * (self.dpi / 160.0) + 0.5)))


DEVICE_PROFILES = [
    DeviceProfile("Kobo Clara 6in", 1072, 1448, 300),
    DeviceProfile("Kindle Paperwhite 6.8in", 1236, 1648, 300),
    DeviceProfile("Nook GlowLight 4 Plus 7.8in", 1404, 1872, 300),
    DeviceProfile("Boox Note Air 10.3in", 1404, 1872, 227),
    DeviceProfile("Pixel Phone Portrait", 1080, 2410, 420),
    DeviceProfile("Large Phone QHD Portrait", 1440, 3120, 560),
    DeviceProfile("Compact Phone Portrait", 750, 1334, 326),
    DeviceProfile("Tablet Landscape", 1920, 1200, 224),
]


def simulate_book_cards_layout(dev: DeviceProfile, has_switcher: bool = False, has_banner: bool = False) -> dict[str, float]:
    sw, sh = dev.width, dev.height
    margin_h = max(dev.scale(12), min(dev.scale(22), int(sw * 0.032)))
    margin_v = dev.scale(12)
    content_w = sw - 2 * margin_h
    header_h = dev.scale(44)
    switcher_h = dev.scale(44) if has_switcher else 0
    banner_h = dev.scale(26) if has_banner else 0
    footer_h = dev.scale(48)
    avail_h = max(dev.scale(200), sh - header_h - switcher_h - banner_h - footer_h - 2 * margin_v - dev.scale(10))

    target_row_h = dev.scale(168)
    per_page = max(2, min(6, avail_h // target_row_h))
    row_h = avail_h // per_page

    pad_v = dev.scale(10)
    gap_h = dev.scale(12)
    max_cover_h = max(dev.scale(80), row_h - 2 * pad_v)
    cover_w = min(dev.scale(92), int(content_w * 0.24), int(max_cover_h * 0.68))
    cover_h = min(max_cover_h, int(cover_w * 1.52))
    text_w = content_w - cover_w - gap_h

    return {
        "content_w": content_w,
        "avail_h": avail_h,
        "per_page": per_page,
        "row_h": row_h,
        "row_h_dp": row_h / (dev.dpi / 160.0),
        "cover_w": cover_w,
        "cover_h": cover_h,
        "text_w": text_w,
        "cover_ratio": cover_w / content_w,
        "text_ratio": text_w / content_w,
        "cover_aspect": cover_h / max(1, cover_w),
    }


def simulate_genre_grid_layout(dev: DeviceProfile) -> dict[str, float]:
    sw, sh = dev.width, dev.height
    margin_h = max(dev.scale(12), min(dev.scale(22), int(sw * 0.032)))
    margin_v = dev.scale(12)
    content_w = sw - 2 * margin_h
    switcher_h = dev.scale(44)
    footer_h = dev.scale(48)
    avail_h = max(dev.scale(200), sh - switcher_h - footer_h - 2 * margin_v - dev.scale(12))

    cols = 3 if content_w >= dev.scale(640) else 2
    col_gap = dev.scale(14)
    row_gap = dev.scale(8)
    target_tile_h = dev.scale(200)
    rows = max(2, min(4, (avail_h + row_gap) // (target_tile_h + row_gap)))
    tile_w = (content_w - (cols - 1) * col_gap) // cols
    tile_h = (avail_h - (rows - 1) * row_gap) // rows

    return {
        "cols": cols,
        "rows": rows,
        "per_page": cols * rows,
        "tile_w": tile_w,
        "tile_h": tile_h,
        "tile_h_dp": tile_h / (dev.dpi / 160.0),
        "total_w": cols * tile_w + (cols - 1) * col_gap,
        "total_h": rows * tile_h + (rows - 1) * row_gap,
        "content_w": content_w,
        "avail_h": avail_h,
    }


@pytest.mark.parametrize("dev", DEVICE_PROFILES, ids=lambda d: d.name)
def test_genre_list_responsive_invariants(dev: DeviceProfile) -> None:
    sw, sh = dev.width, dev.height
    margin_h = max(dev.scale(12), min(dev.scale(22), int(sw * 0.032)))
    margin_v = dev.scale(12)
    switcher_h = dev.scale(44)
    header_h = dev.scale(44)
    footer_h = dev.scale(48)
    avail_h = max(dev.scale(200), sh - switcher_h - header_h - footer_h - 2 * margin_v - dev.scale(12))
    target_list_h = dev.scale(56)
    per_page = max(6, min(14, avail_h // target_list_h))
    list_row_h = (avail_h - (per_page - 1) * dev.scale(1)) // per_page
    row_h_dp = list_row_h / (dev.dpi / 160.0)
    assert 6 <= per_page <= 14
    assert per_page * list_row_h <= avail_h
    assert 38.0 <= row_h_dp <= 120.0, f"{dev.name}: list_row_h_dp={row_h_dp:.1f}"


@pytest.mark.parametrize("dev", DEVICE_PROFILES, ids=lambda d: d.name)
def test_genre_grid_responsive_invariants(dev: DeviceProfile) -> None:
    g = simulate_genre_grid_layout(dev)
    assert g["cols"] in (2, 3)
    assert 2 <= g["rows"] <= 4
    assert g["total_w"] <= g["content_w"]
    assert g["total_h"] <= g["avail_h"]
    assert 160.0 <= g["tile_h_dp"] <= 340.0, f"{dev.name}: tile_h_dp={g['tile_h_dp']:.1f}"


@pytest.mark.parametrize("dev", DEVICE_PROFILES, ids=lambda d: d.name)
def test_authors_directory_responsive_invariants(dev: DeviceProfile) -> None:
    sw, sh = dev.width, dev.height
    margin_h = max(dev.scale(12), min(dev.scale(22), int(sw * 0.032)))
    margin_v = dev.scale(12)
    content_w = sw - 2 * margin_h
    switcher_h = dev.scale(44)
    footer_h = dev.scale(48)
    extra_v = dev.scale(14 + 78)
    avail_h = max(dev.scale(200), sh - switcher_h - footer_h - 2 * margin_v - extra_v)

    target_row_h = dev.scale(74)
    per_page = max(5, min(11, avail_h // target_row_h))
    row_h = (avail_h - (per_page - 1) * dev.scale(1)) // per_page

    # 6 wide letter-range pills must stay e-ink fat-finger friendly (>= 44dp wide!) on every device
    pill_gap = dev.scale(6)
    pill_w = (content_w - 5 * pill_gap) // 6
    pill_w_dp = pill_w / (dev.dpi / 160.0)

    assert 5 <= per_page <= 11
    assert per_page * row_h <= avail_h
    assert pill_w_dp >= 44.0, f"{dev.name}: letter-range pill too narrow ({pill_w_dp:.1f}dp)"


@pytest.mark.parametrize("dev", DEVICE_PROFILES, ids=lambda d: d.name)
def test_book_cards_responsive_invariants(dev: DeviceProfile) -> None:
    layout = simulate_book_cards_layout(dev, has_switcher=True, has_banner=True)

    # Never fewer than 2 rows or more than 6 rows, and rows never overflow avail_h
    assert 2 <= layout["per_page"] <= 6
    assert layout["per_page"] * layout["row_h"] <= layout["avail_h"]

    # No giant vertical whitespace on tall phones, and no squished rows on small e-ink
    assert 130.0 <= layout["row_h_dp"] <= 260.0, f"{dev.name}: row_h_dp={layout['row_h_dp']:.1f}"

    # Cover never crushes text on narrow phones; text always gets >= 70% width
    assert layout["cover_ratio"] <= 0.25, f"{dev.name}: cover_ratio={layout['cover_ratio']:.2f}"
    assert layout["text_ratio"] >= 0.70, f"{dev.name}: text_ratio={layout['text_ratio']:.2f}"

    # Cover keeps clean ~2:3 book aspect ratio (never stretched into a tall skinny column)
    assert 1.35 <= layout["cover_aspect"] <= 1.60, f"{dev.name}: cover_aspect={layout['cover_aspect']:.2f}"


@pytest.mark.parametrize("dev", DEVICE_PROFILES, ids=lambda d: d.name)
def test_responsive_footer_never_exceeds_content_width(dev: DeviceProfile) -> None:
    """Responsive footer greedy packer must always fit within content_w on every device profile."""
    sw = dev.width
    margin_h = max(dev.scale(12), min(dev.scale(22), int(sw * 0.032)))
    content_w = sw - 2 * margin_h

    def est_btn_w(label: str, font_size: int = 13, pill: bool = True) -> int:
        char_w = max(8, int(font_size * 0.68))
        pad = dev.scale(16) + dev.scale(2) if pill else dev.scale(12)
        return len(label) * char_w + pad

    nav_gap = dev.scale(10)
    gap = dev.scale(8)
    mandatory_w = (
        est_btn_w("← Prev", 16, False)
        + nav_gap
        + est_btn_w("2 / 5", 15, False)
        + nav_gap
        + est_btn_w("Next →", 16, False)
        + gap
        + est_btn_w("Close", 16, False)
    )
    more_w = est_btn_w("⋯", 13, True)
    action_ws = [est_btn_w(lbl, 13, True) for lbl in ("Discover", "Search", "Filter ✓", "Sort", "Sync (5)", "Layout")]

    if mandatory_w + more_w + gap > content_w:
        nav_gap = dev.scale(4)
        gap = dev.scale(4)
        mandatory_w = (
            est_btn_w("← Prev", 16, False)
            + nav_gap
            + est_btn_w("2 / 5", 15, False)
            + nav_gap
            + est_btn_w("Next →", 16, False)
            + gap
            + est_btn_w("Close", 16, False)
        )

    all_w = sum(w + gap for w in action_ws)
    if mandatory_w + all_w <= content_w:
        final_w = mandatory_w + all_w
    else:
        budget = content_w - mandatory_w - (more_w + gap)
        used = 0
        for w in action_ws:
            if used + w + gap <= budget:
                used += w + gap
        final_w = mandatory_w + used + (more_w + gap)

    assert final_w <= content_w, f"{dev.name}: footer_w={final_w} > content_w={content_w}"
