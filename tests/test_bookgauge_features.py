"""Behavioral & syntax-safety tests for BookGauge Section 2 features, Authors Directory, and Lua hygiene."""

from __future__ import annotations

import re
from pathlib import Path

import pytest

ROOT = Path(__file__).resolve().parent.parent
LUA_FILES = sorted(
    [
        p for p in list((ROOT / "plugins").rglob("*.lua")) + list((ROOT / "patches").rglob("*.lua"))
        if not p.name.endswith(".example.lua")
    ]
)


def _strip_lua_strings_and_comments(src: str) -> str:
    # Remove long comments --[=[...]=] and --[[...]]
    src = re.sub(r"--\[(=*)\[.*?\]\1\]", "", src, flags=re.S)
    # Remove long strings [=[...]=] and [[...]]
    src = re.sub(r"\[(=*)\[.*?\]\1\]", '""', src, flags=re.S)
    out_lines = []
    for line in src.splitlines():
        cleaned = re.sub(r'"(?:\\.|[^"\\])*"', '""', line)
        cleaned = re.sub(r"'(?:\\.|[^'\\])*'", "''", cleaned)
        cleaned = re.sub(r"--.*$", "", cleaned)
        out_lines.append(cleaned)
    return "\n".join(out_lines)


@pytest.mark.parametrize("lua_path", LUA_FILES, ids=lambda p: str(p.relative_to(ROOT)))
def test_lua_block_balance_and_single_line_if_guards(lua_path: Path) -> None:
    """Catch missing 'end' statements (like single-line `if ... then return ...` without `end`)."""
    raw = lua_path.read_text(encoding="utf-8")
    cleaned = _strip_lua_strings_and_comments(raw)

    # 1. Catch single-line `if ... then return ...` missing `end` on the same line
    for lineno, line in enumerate(cleaned.splitlines(), start=1):
        if re.search(r"\bif\b.+\bthen\b\s+return\b", line) and not re.search(r"\bend\b", line):
            pytest.fail(f"{lua_path.name}:{lineno} has single-line `if ... then return ...` missing `end`: {line.strip()}")

    # 2. Verify global opener/closer balance: (function + if + do) == end, and repeat == until
    tokens = re.findall(r"\b(?:function|if|elseif|do|end|repeat|until)\b", cleaned)
    depth = 0
    repeat_depth = 0
    for tok in tokens:
        if tok in ("function", "if", "do"):
            depth += 1
        elif tok == "end":
            depth -= 1
            assert depth >= 0, f"{lua_path.name}: unexpected extra `end` (depth went negative)"
        elif tok == "repeat":
            repeat_depth += 1
        elif tok == "until":
            repeat_depth -= 1
            assert repeat_depth >= 0, f"{lua_path.name}: unexpected `until` without `repeat`"
    assert depth == 0, f"{lua_path.name}: unbalanced Lua blocks (net depth={depth}, missing `end`?)"
    assert repeat_depth == 0, f"{lua_path.name}: unbalanced repeat/until (net={repeat_depth})"


def test_hexcolor_ffi_cdata_safety() -> None:
    """LuaJIT Blitbuffer Color cdata crashes on `~= nil` (__eq); must use truthy check."""
    main_src = (ROOT / "main.lua").read_text(encoding="utf-8")
    assert "_color_cache[hex] ~= nil" not in main_src
    assert "local cached = _color_cache[hex]" in main_src
    assert "if cached then return cached end" in main_src


def test_no_undefined_widget_references_in_main() -> None:
    """Every KOReader widget class used with `:new` in main.lua must be required/defined."""
    main_src = (ROOT / "main.lua").read_text(encoding="utf-8")
    used_widgets = set(re.findall(r"\b([A-Z][A-Za-z0-9_]+):new\s*[{(]", main_src))
    for w in sorted(used_widgets):
        defined = (
            re.search(rf"\blocal\s+{re.escape(w)}\b", main_src) is not None
            or re.search(rf"\b{re.escape(w)}\s*=", main_src) is not None
        )
        assert defined, f"main.lua calls {w}:new(...) but `{w}` is never imported or defined!"


# --- Pure-Python mirror tests for Section 2 & Authors behavioral edge cases ---

def _py_normalize_author(raw: str | None) -> str:
    if not isinstance(raw, str):
        return "Unknown Author"
    s = re.sub(r"[\r\n].*$", "", raw)
    s = re.sub(r"[\s;,\.]+$", "", s).lstrip()
    if not s:
        return "Unknown Author"
    if " and " not in s.lower() and "&" not in s:
        m = re.match(r"^([^,]+),\s*([^,]+)$", s)
        if m and m.group(1) and m.group(2):
            s = f"{m.group(2)} {m.group(1)}"
    return s


def _py_split_keywords(raw: str, filepath: str) -> list[str]:
    out: list[str] = []
    seen: set[str] = set()
    is_pdf = filepath.lower().endswith(".pdf")

    def push(tok: str) -> None:
        t = tok.strip()
        if t and t.lower() not in seen:
            seen.add(t.lower())
            out.append(t)

    for line in re.split(r"[\r\n]+", raw):
        trimmed = line.strip()
        if not trimmed:
            continue
        is_structured = re.match(r"^#?[A-Za-z][A-Za-z ]*:\s*.+$", trimmed) is not None
        if not is_structured and (is_pdf or ";" in trimmed or "|" in trimmed):
            sep = r"[;|,]+" if is_pdf else r"[;|]+"
            for part in re.split(sep, trimmed):
                push(part)
        else:
            push(trimmed)
    return out


@pytest.mark.parametrize(
    "raw,expected",
    [
        ("Agassi, Andre", "Andre Agassi"),
        ("Sheehan, Neil", "Neil Sheehan"),
        ("James Islington;", "James Islington"),
        ("Patrick Radden Keefe", "Patrick Radden Keefe"),
        ("Neil Gaiman & Terry Pratchett", "Neil Gaiman & Terry Pratchett"),
        ("Vincent Bugliosi and Curt Gentry", "Vincent Bugliosi and Curt Gentry"),
        ("", "Unknown Author"),
        (None, "Unknown Author"),
    ],
)
def test_author_normalization_rules(raw: str | None, expected: str) -> None:
    assert _py_normalize_author(raw) == expected


def test_pdf_and_calibre_keyword_tokenization() -> None:
    # PDF comma-packed Calibre tags split cleanly
    pdf_tags = _py_split_keywords("Sci-Fi, Space Opera, Robots; Cyberpunk", "/sdcard/eBooks/book.pdf")
    assert pdf_tags == ["Sci-Fi", "Space Opera", "Robots", "Cyberpunk"]

    # Structured Mood/Effort tags with commas are preserved intact even in PDFs
    structured = _py_split_keywords(
        "Genre: Cozy Fantasy\nMood: Warm, hopeful, and witty\nEffort: 2/5 (Light)\nPace: Fast",
        "/sdcard/eBooks/cozy.pdf",
    )
    assert "Mood: Warm, hopeful, and witty" in structured
    assert "Genre: Cozy Fantasy" in structured
    assert "Effort: 2/5 (Light)" in structured
    assert "Pace: Fast" in structured
