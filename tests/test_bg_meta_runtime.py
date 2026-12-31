"""Real Lua runtime tests for plugins/bookgauge.koplugin/bg_meta.lua (no Python mirrors)."""

from __future__ import annotations

import json
from pathlib import Path
from typing import Any

import pytest
from lupa import LuaRuntime

ROOT = Path(__file__).resolve().parents[1]
BG_DIR = ROOT


def _make_meta_env(
    tmp_path: Path,
    book_infos: dict[str, dict[str, Any]] | None = None,
    doc_settings: dict[str, dict[str, Any]] | None = None,
    with_bookinfomanager: bool = True,
):
    """Create an isolated Lua runtime that loads the REAL bg_store.lua and bg_meta.lua."""
    lua = LuaRuntime(unpack_returned_tuples=True)
    lua.execute(f"package.path = {json.dumps(str(BG_DIR / '?.lua'))} .. ';' .. package.path")

    books_root = tmp_path / "books"
    books_root.mkdir(parents=True, exist_ok=True)

    def _to_lua(v: Any) -> Any:
        if isinstance(v, list):
            t = lua.table()
            for i, item in enumerate(v, start=1):
                t[i] = _to_lua(item)
            return t
        if isinstance(v, dict):
            t = lua.table()
            for k, val in v.items():
                t[k] = _to_lua(val)
            return t
        return v

    info_map = {str(Path(k)): v for k, v in (book_infos or {}).items()}
    ds_map = {str(Path(k)): v for k, v in (doc_settings or {}).items()}

    def _py_get_book_info(path: str, get_cover: bool = False):
        entry = info_map.get(str(Path(path)))
        return _to_lua(entry) if entry is not None else None

    def _py_has_sidecar(path: str) -> bool:
        return str(Path(path)) in ds_map

    def _py_get_ds(path: str):
        entry = ds_map.get(str(Path(path)))
        return _to_lua(entry) if entry is not None else None

    def _py_lfs_attr(path: str, field: str | None = None):
        p = Path(path)
        if not p.exists():
            return None
        mode = "directory" if p.is_dir() else "file"
        size = p.stat().st_size if p.is_file() else 0
        if field == "mode":
            return mode
        if field == "size":
            return size
        return _to_lua({"mode": mode, "size": size})

    def _py_lfs_list(path: str):
        p = Path(path)
        if not p.is_dir():
            raise OSError(f"Not a directory: {path}")
        return _to_lua([".", ".."] + sorted(c.name for c in p.iterdir()))

    lua.globals()._py_data_dir = str(tmp_path)
    lua.globals()._py_books_root = str(books_root)
    lua.globals()._py_get_book_info = _py_get_book_info
    lua.globals()._py_has_sidecar = _py_has_sidecar
    lua.globals()._py_get_ds = _py_get_ds
    lua.globals()._py_lfs_attr = _py_lfs_attr
    lua.globals()._py_lfs_list = _py_lfs_list
    lua.globals()._py_with_bim = with_bookinfomanager

    lua.execute(
        r"""
        package.loaded["datastorage"] = {
            getDataDir = function() return _py_data_dir end,
            getSettingsDir = function() return _py_data_dir end,
            getBaseDir = function() return _py_data_dir end,
        }
        package.loaded["device"] = {
            home_dir = _py_books_root,
        }
        local _stores = {}
        package.loaded["luasettings"] = {
            open = function(_, path)
                if not _stores[path] then
                    local data = {}
                    _stores[path] = {
                        data = data,
                        readSetting = function(self, k, default)
                            if self.data[k] == nil then return default end
                            return self.data[k]
                        end,
                        saveSetting = function(self, k, v) self.data[k] = v end,
                        delSetting = function(self, k) self.data[k] = nil end,
                        isTrue = function(self, k) return self.data[k] == true end,
                        nilOrTrue = function(self, k) return self.data[k] ~= false end,
                        flush = function(self) return true end,
                    }
                end
                return _stores[path]
            end,
        }
        package.loaded["libs/libkoreader-lfs"] = {
            attributes = function(p, field) return _py_lfs_attr(p, field) end,
            dir = function(p)
                local items = _py_lfs_list(p)
                local i = 0
                return function()
                    i = i + 1
                    return items[i]
                end
            end,
        }
        if _py_with_bim then
            package.loaded["bookinfomanager"] = {
                getBookInfo = function(_, filepath, get_cover)
                    return _py_get_book_info(filepath, get_cover)
                end,
                extractBookInfo = function() return true end,
            }
        else
            package.preload["bookinfomanager"] = function()
                error("bookinfomanager not installed")
            end
        end
        package.loaded["docsettings"] = {
            hasSidecarFile = function(_, filepath) return _py_has_sidecar(filepath) end,
            open = function(_, filepath)
                local d = _py_get_ds(filepath)
                if not d then return nil end
                return {
                    readSetting = function(_, k) return d[k] end,
                }
            end,
        }
        """
    )
    return lua, books_root


@pytest.mark.parametrize(
    "raw,expected",
    [
        ("Agassi, Andre", "Andre Agassi"),
        ("Sheehan, Neil", "Neil Sheehan"),
        ("James Islington;", "James Islington"),
        ("Patrick Radden Keefe", "Patrick Radden Keefe"),
        ("Neil Gaiman & Terry Pratchett", "Neil Gaiman & Terry Pratchett"),
        ("Vincent Bugliosi and Curt Gentry", "Vincent Bugliosi and Curt Gentry"),
        ("Terry Pratchett\nStephen Briggs", "Terry Pratchett"),
        ("", "Unknown Author"),
        (None, "Unknown Author"),
    ],
)
def test_bg_meta_normalize_author_name(tmp_path: Path, raw: str | None, expected: str) -> None:
    lua, _ = _make_meta_env(tmp_path)
    meta = lua.eval('(require("bg_meta"))')
    assert meta.normalizeAuthorName(raw) == expected


def test_bg_meta_split_keywords_epub_and_pdf(tmp_path: Path) -> None:
    lua, _ = _make_meta_env(tmp_path)
    meta = lua.eval('(require("bg_meta"))')

    pdf_toks = list(meta.splitKeywords("Sci-Fi, Space Opera, Robots; Cyberpunk", "/books/b.pdf").values())
    assert pdf_toks == ["Sci-Fi", "Space Opera", "Robots", "Cyberpunk"]

    structured = list(
        meta.splitKeywords(
            "Genre: Cozy Fantasy\nMood: Warm, hopeful, and witty\nEffort: 2/5 (Light)\nPace: Fast",
            "/books/cozy.pdf",
        ).values()
    )
    assert "Mood: Warm, hopeful, and witty" in structured
    assert "Genre: Cozy Fantasy" in structured


def test_bg_meta_missing_bookinfomanager_graceful(tmp_path: Path) -> None:
    lua, books_root = _make_meta_env(tmp_path, with_bookinfomanager=False)
    ep = books_root / "dune.epub"
    ep.write_bytes(b"x" * 500_000)

    meta = lua.eval('(require("bg_meta"))')
    m = meta.parseBookMeta(str(ep), False)
    assert m is not None
    assert m["title"] is None
    assert m["length_bucket"] is not None
    assert m["reading_status"] == "unread"


def test_bg_meta_retail_epub_canonical_genre_over_positional_t4(tmp_path: Path) -> None:
    """Stock retail EPUBs with 4+ arbitrary subjects must classify canonically instead of using themes[4]."""
    books_root = tmp_path / "books"
    books_root.mkdir(parents=True, exist_ok=True)
    retail_ep = books_root / "retail_fantasy.epub"
    retail_ep.write_bytes(b"x" * 400_000)
    bg_ep = books_root / "bookgauge_opf.epub"
    bg_ep.write_bytes(b"x" * 400_000)

    book_infos = {
        str(retail_ep): {
            "title": "The Dragon Crown",
            "authors": "Jane Doe",
            "keywords": "19th century\nDragons\nMagic\nElectronic books\nJuvenile",
        },
        str(bg_ep): {
            "title": "Guards! Guards!",
            "authors": "Terry Pratchett",
            "keywords": "Pace: Medium-Fast Pace\nEffort to Read: 2/5 (Witty)\nSatire\nUnderdogs\nDragons\nFantasy\nComic Fantasy",
        },
    }
    lua, _ = _make_meta_env(tmp_path, book_infos=book_infos)
    meta = lua.eval('(require("bg_meta"))')

    groups = list(meta.scanTagGenres(str(books_root)).values())
    labels = [g["label"] for g in groups]
    assert "Fantasy" in labels
    assert "Electronic books" not in labels
    assert len(groups) == 1
    assert len(groups[0]["books"]) == 2


def test_bg_meta_empty_and_flat_library_fallbacks(tmp_path: Path) -> None:
    lua, books_root = _make_meta_env(tmp_path)
    meta = lua.eval('(require("bg_meta"))')
    store = lua.eval('(require("bg_store"))')

    # Empty library: 0 books -> 0 genres, no crash
    assert len(meta.scanTopGenres(str(books_root))) == 0
    assert len(meta.groupByAuthor(meta.getLibraryBooks(str(books_root), True))) == 0
    assert len(meta.groupBySeries(meta.getLibraryBooks(str(books_root), True))) == 0

    # Flat library with folders mode -> falls back to All Books
    (books_root / "plain.epub").write_bytes(b"x" * 200_000)
    store.setGenreSource("folders")
    meta.invalidateCache()
    genres = list(meta.scanTopGenres(str(books_root)).values())
    assert len(genres) == 1
    assert genres[0]["label"] == "All Books"


def test_bg_meta_series_filter_sort_and_reading_status(tmp_path: Path) -> None:
    books_root = tmp_path / "books"
    books_root.mkdir(parents=True, exist_ok=True)
    b1 = books_root / "watch1.epub"
    b2 = books_root / "watch2.epub"
    b3 = books_root / "witches1.epub"
    for p in (b1, b2, b3):
        p.write_bytes(b"x" * 350_000)

    book_infos = {
        str(b1): {
            "title": "Guards! Guards!",
            "authors": "Pratchett, Terry",
            "series": "Discworld: City Watch",
            "series_index": 1,
            "pages": 400,
            "keywords": "Genre: Fantasy\nPace: Fast Pace\nEffort to Read: 2/5 (Light)",
        },
        str(b2): {
            "title": "Men at Arms",
            "authors": "Terry Pratchett",
            "series": "Discworld: City Watch",
            "series_index": 2,
            "pages": 380,
            "keywords": "Genre: Fantasy\nPace: Fast Pace\nEffort to Read: 2/5 (Light)",
        },
        str(b3): {
            "title": "Wyrd Sisters",
            "authors": "Terry Pratchett",
            "series": "Discworld: Witches",
            "series_index": 1,
            "pages": 320,
            "keywords": "Genre: Fantasy\nPace: Steady Pace\nEffort to Read: 3/5 (Moderate)",
        },
    }
    doc_settings = {
        str(b1): {"summary": {"status": "complete"}, "percent_finished": 1.0},
        str(b2): {"summary": {"status": "reading"}, "percent_finished": 0.45},
        str(b3): {"summary": {"status": "abandoned"}, "percent_finished": 0.2},
    }
    lua, _ = _make_meta_env(tmp_path, book_infos=book_infos, doc_settings=doc_settings)
    meta = lua.eval('(require("bg_meta"))')

    all_books = meta.getLibraryBooks(str(books_root), True)
    assert len(all_books) == 3

    # Reading statuses
    fin, pct, st = meta.getReadingProgress(str(b1))
    assert fin is True and pct == 100 and st == "finished"
    fin2, pct2, st2 = meta.getReadingProgress(str(b2))
    assert fin2 is False and pct2 == 45 and st2 == "reading"
    fin3, pct3, st3 = meta.getReadingProgress(str(b3))
    assert fin3 is False and pct3 == 20 and st3 == "abandoned"

    # Nested series grouping
    s_groups = list(meta.groupBySeries(all_books).values())
    assert len(s_groups) == 1
    assert s_groups[0]["label"] == "Discworld"
    assert len(s_groups[0]["subgenres"]) == 3  # All Discworld + City Watch + Witches

    # Filter & sort
    criteria = lua.table_from({"status": "reading", "genre": "Fantasy", "effort": "easy"})
    filtered = list(meta.filterBooksByCriteria(all_books, criteria).values())
    assert len(filtered) == 1 and Path(filtered[0]["path"]) == b2

    sorted_len = list(meta.sortBooks(all_books, "length").values())
    assert [Path(b["path"]) for b in sorted_len] == [b3, b2, b1]
