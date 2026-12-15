"""Environment-driven configuration for the Telegram agent."""

from __future__ import annotations

import os
from dataclasses import dataclass
from pathlib import Path

DEFAULT_TOOLS = ("terminal", "file_editor", "task_tracker", "glob", "grep")


def _bool(raw: str | None, default: bool = False) -> bool:
    if raw is None:
        return default
    return raw.strip().lower() in {"1", "true", "yes", "on"}


def _ids(raw: str | None) -> frozenset[int]:
    if not raw:
        return frozenset()
    found: set[int] = set()
    for chunk in raw.replace(";", ",").split(","):
        chunk = chunk.strip()
        if chunk.lstrip("-").isdigit():
            found.add(int(chunk))
    return frozenset(found)


@dataclass(frozen=True)
class Config:
    bot_token: str
    allowed_users: frozenset[int]
    allow_everyone: bool
    llm_model: str
    llm_api_key: str
    llm_base_url: str | None
    workspace_root: Path
    persistence_root: Path
    persona_file: Path | None
    tools: tuple[str, ...]
    max_iterations: int
    max_parallel_chats: int
    edits_per_second: float

    @classmethod
    def from_env(cls, env: dict[str, str] | None = None) -> Config:
        e = os.environ if env is None else env

        token = (e.get("TELEGRAM_BOT_TOKEN") or "").strip()
        if not token:
            raise ValueError("TELEGRAM_BOT_TOKEN is not set")

        allowed = _ids(e.get("ALLOWED_USER_IDS"))
        allow_everyone = _bool(e.get("ALLOW_EVERYONE"))
        if not allowed and not allow_everyone:
            raise ValueError(
                "ALLOWED_USER_IDS is empty. Set it (comma-separated numeric ids) "
                "or ALLOW_EVERYONE=1 to accept any sender."
            )

        model = (e.get("LLM_MODEL") or "").strip()
        if not model:
            raise ValueError("LLM_MODEL is not set (e.g. anthropic/claude-sonnet-4-5)")

        base_url = (e.get("LLM_BASE_URL") or "").strip() or None
        api_key = (e.get("LLM_API_KEY") or "").strip()
        if not api_key and not base_url:
            raise ValueError("LLM_API_KEY is not set")

        persona = (e.get("PERSONA_FILE") or "").strip()
        persona_file = Path(persona).expanduser() if persona else None

        tools_raw = (e.get("AGENT_TOOLS") or "").strip()
        tools = tuple(t.strip() for t in tools_raw.split(",") if t.strip()) or DEFAULT_TOOLS

        return cls(
            bot_token=token,
            allowed_users=allowed,
            allow_everyone=allow_everyone,
            llm_model=model,
            llm_api_key=api_key,
            llm_base_url=base_url,
            workspace_root=Path(e.get("WORKSPACE_ROOT") or "./workspaces").expanduser(),
            persistence_root=Path(e.get("PERSISTENCE_ROOT") or "./.conversations").expanduser(),
            persona_file=persona_file,
            tools=tools,
            max_iterations=int(e.get("MAX_ITERATIONS") or 200),
            max_parallel_chats=int(e.get("MAX_PARALLEL_CHATS") or 2),
            edits_per_second=float(e.get("EDITS_PER_SECOND") or 1.0),
        )

    def may_talk_to(self, user_id: int) -> bool:
        return self.allow_everyone or user_id in self.allowed_users
