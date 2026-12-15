"""System-prompt assembly: persona file + Telegram-specific operating rules."""

from __future__ import annotations

import platform
from pathlib import Path

BASE_RULES = """\
You are answering over Telegram, one chat per user. Rules that follow from the medium:

- Keep replies short unless the user asks for depth. No preamble, no "let me know if".
- Never paste more than ~40 lines of code or logs into the chat. Write big output to a
  file in the workspace and tell the user the path; they can fetch it with /get <path>.
- Markdown is allowed (bold, inline code, fenced code). Tables do not render — use lists.
- You have real tools: shell, file editing, task tracking, file search. Use them instead
  of guessing. Verify before claiming.
- The workspace is yours alone for this chat. Anything you leave there persists.
- If a task will take several minutes, say what you are doing first, then do it.
- Ask before destructive shell commands that touch paths outside the workspace.
"""


def build_system_suffix(persona_file: Path | None, workspace: Path) -> str:
    parts: list[str] = []
    persona = _read(persona_file)
    if persona:
        parts.append(persona.strip())
    parts.append(BASE_RULES.strip())
    parts.append(
        "Environment: "
        f"{platform.system()} {platform.machine()}, python {platform.python_version()}, "
        f"workspace {workspace}."
    )
    return "\n\n".join(parts)


def _read(path: Path | None) -> str:
    if path is None:
        return ""
    try:
        return path.expanduser().read_text(encoding="utf-8")
    except OSError:
        return ""
