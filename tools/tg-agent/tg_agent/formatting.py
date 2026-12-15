"""Markdown -> Telegram HTML, and chunking under the 4096-character limit."""

from __future__ import annotations

import html
import re

LIMIT = 3800  # headroom under Telegram's 4096

_FENCE = re.compile(r"```([\w+-]*)\n?(.*?)```", re.S)
_INLINE = re.compile(r"`([^`\n]+)`")
_BOLD = re.compile(r"\*\*([^*\n]+)\*\*")
_HEADING = re.compile(r"^#{1,6}\s+(.*)$", re.M)


def _escape(text: str) -> str:
    return html.escape(text, quote=False)


def _inline_markup(text: str) -> str:
    out = _escape(text)
    out = _INLINE.sub(lambda m: f"<code>{m.group(1)}</code>", out)
    out = _BOLD.sub(lambda m: f"<b>{m.group(1)}</b>", out)
    out = _HEADING.sub(lambda m: f"<b>{m.group(1)}</b>", out)
    return out


def to_html(text: str) -> str:
    """Convert the subset of Markdown an LLM actually emits into Telegram HTML."""
    parts: list[str] = []
    pos = 0
    for match in _FENCE.finditer(text):
        parts.append(_inline_markup(text[pos : match.start()]))
        parts.append(f"<pre>{_escape(match.group(2).strip(chr(10)))}</pre>")
        pos = match.end()
    parts.append(_inline_markup(text[pos:]))
    return "".join(parts)


def chunks(text: str, limit: int = LIMIT) -> list[str]:
    """Split on line boundaries, hard-split any single oversized line."""
    if not text:
        return []
    out: list[str] = []
    current = ""
    for line in text.splitlines(keepends=True):
        while len(line) > limit:
            if current:
                out.append(current)
                current = ""
            out.append(line[:limit])
            line = line[limit:]
        if len(current) + len(line) > limit:
            out.append(current)
            current = ""
        current += line
    if current:
        out.append(current)
    return [c for c in (c.strip("\n") for c in out) if c]


def to_telegram_chunks(text: str, limit: int = LIMIT) -> list[str]:
    return [to_html(c) for c in chunks(text, limit)]
