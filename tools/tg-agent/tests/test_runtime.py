"""Wiring test: the agent and conversation must build without any network call."""

from __future__ import annotations

import os

os.environ.setdefault("OPENHANDS_SUPPRESS_BANNER", "1")

from tg_agent.config import Config  # noqa: E402
from tg_agent.sessions import SessionManager  # noqa: E402


def _cfg(tmp_path) -> Config:
    return Config.from_env(
        {
            "TELEGRAM_BOT_TOKEN": "t",
            "ALLOWED_USER_IDS": "1",
            "LLM_MODEL": "openai/gpt-4o-mini",
            "LLM_API_KEY": "sk-test",
            "WORKSPACE_ROOT": str(tmp_path / "ws"),
            "PERSISTENCE_ROOT": str(tmp_path / "conv"),
            "AGENT_TOOLS": "terminal,file_editor,task_tracker,glob,grep",
        }
    )


def test_session_builds_with_tools_and_workspace(tmp_path):
    manager = SessionManager(_cfg(tmp_path))
    session = manager.get(7)

    assert session.workspace.is_dir()
    assert (session.workspace / "uploads").is_dir()
    names = {tool.name for tool in session.conversation.agent.tools}
    assert {"terminal", "file_editor"} <= names
    assert len(session.conversation.state.events) == 0


def test_conversation_id_is_stable_and_reset_creates_new(tmp_path):
    manager = SessionManager(_cfg(tmp_path))
    first = manager.get(7).conversation_id
    manager._sessions.clear()  # simulate a restart
    assert manager.get(7).conversation_id == first
    assert manager.reset(7).conversation_id != first
