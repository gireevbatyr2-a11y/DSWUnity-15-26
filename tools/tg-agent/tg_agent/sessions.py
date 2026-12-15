"""Per-chat agent sessions: workspace, LLM, tools, persistence, live progress."""

from __future__ import annotations

import logging
import threading
import uuid
from dataclasses import dataclass, field
from pathlib import Path

from openhands.sdk import LLM, Agent, AgentContext, Conversation, Tool
from openhands.sdk.event import MessageEvent
from openhands.tools.file_editor import FileEditorTool
from openhands.tools.glob import GlobTool
from openhands.tools.grep import GrepTool
from openhands.tools.task_tracker import TaskTrackerTool
from openhands.tools.terminal import TerminalTool

from .config import Config
from .persona import build_system_suffix

log = logging.getLogger(__name__)

TOOL_CLASSES = {
    "terminal": TerminalTool,
    "file_editor": FileEditorTool,
    "task_tracker": TaskTrackerTool,
    "glob": GlobTool,
    "grep": GrepTool,
}

CONVERSATION_FILE = ".conversation_id"


class LiveView:
    """Agent thread writes, the Telegram poller reads. Never blocks the agent."""

    def __init__(self) -> None:
        self._lock = threading.Lock()
        self._text = ""
        self._tool = ""
        self._actions = 0

    def on_token(self, chunk) -> None:
        piece = _delta_text(chunk)
        if not piece:
            return
        with self._lock:
            self._text += piece

    def on_event(self, event) -> None:
        if type(event).__name__ != "ActionEvent":
            return
        action = getattr(event, "action", None)
        name = getattr(action, "tool_name", None) or getattr(action, "kind", None)
        if name:
            with self._lock:
                self._tool = str(name)
                self._actions += 1

    def snapshot(self) -> tuple[str, str, int]:
        with self._lock:
            return self._text, self._tool, self._actions

    def reset(self) -> None:
        with self._lock:
            self._text = ""
            self._tool = ""
            self._actions = 0


def _delta_text(chunk) -> str:
    out = []
    for choice in getattr(chunk, "choices", []) or []:
        delta = getattr(choice, "delta", None)
        content = getattr(delta, "content", None) if delta is not None else None
        if isinstance(content, str):
            out.append(content)
    return "".join(out)


@dataclass
class ChatSession:
    chat_id: int
    workspace: Path
    conversation_id: uuid.UUID
    conversation: Conversation
    live: LiveView = field(default_factory=LiveView)
    lock: threading.Lock = field(default_factory=threading.Lock)

    def last_agent_text(self) -> str:
        for event in reversed(list(self.conversation.state.events)):
            if not isinstance(event, MessageEvent):
                continue
            if str(getattr(event.source, "value", event.source)) != "agent":
                continue
            text = _message_text(event)
            if text.strip():
                return text
        return ""

    def pause(self) -> None:
        try:
            self.conversation.pause()
        except Exception:  # noqa: BLE001 - pause must never raise into the UI
            log.exception("pause failed")

    def close(self) -> None:
        try:
            self.conversation.close()
        except Exception:  # noqa: BLE001
            log.exception("close failed")


def _message_text(event: MessageEvent) -> str:
    content = getattr(getattr(event, "llm_message", None), "content", None) or []
    parts = []
    for item in content:
        text = getattr(item, "text", None)
        if isinstance(text, str):
            parts.append(text)
    return "".join(parts)


class SessionManager:
    def __init__(self, cfg: Config) -> None:
        self.cfg = cfg
        self.cfg.workspace_root.mkdir(parents=True, exist_ok=True)
        self.cfg.persistence_root.mkdir(parents=True, exist_ok=True)
        self._sessions: dict[int, ChatSession] = {}
        self._lock = threading.Lock()

    def get(self, chat_id: int) -> ChatSession:
        with self._lock:
            session = self._sessions.get(chat_id)
            if session is None:
                session = self._open(chat_id, fresh=False)
                self._sessions[chat_id] = session
            return session

    def reset(self, chat_id: int) -> ChatSession:
        with self._lock:
            old = self._sessions.pop(chat_id, None)
            if old is not None:
                old.close()
            session = self._open(chat_id, fresh=True)
            self._sessions[chat_id] = session
            return session

    def _open(self, chat_id: int, fresh: bool) -> ChatSession:
        workspace = self.cfg.workspace_root / f"chat_{chat_id}"
        workspace.mkdir(parents=True, exist_ok=True)
        (workspace / "uploads").mkdir(exist_ok=True)

        conversation_id = _conversation_id(workspace, fresh)
        agent = self._build_agent(workspace)
        live = LiveView()
        conversation = Conversation(
            agent=agent,
            workspace=str(workspace),
            persistence_dir=str(self.cfg.persistence_root),
            conversation_id=conversation_id,
            callbacks=[live.on_event],
            token_callbacks=[live.on_token],
            max_iteration_per_run=self.cfg.max_iterations,
        )
        log.info("chat %s -> conversation %s at %s", chat_id, conversation_id, workspace)
        return ChatSession(
            chat_id=chat_id,
            workspace=workspace,
            conversation_id=conversation_id,
            conversation=conversation,
            live=live,
        )

    def _build_agent(self, workspace: Path) -> Agent:
        llm = LLM(
            model=self.cfg.llm_model,
            api_key=self.cfg.llm_api_key or None,
            base_url=self.cfg.llm_base_url,
            stream=True,
            usage_id=f"tg-{workspace.name}",
        )
        tools = [Tool(name=name) for name in self.cfg.tools if name in TOOL_CLASSES]
        context = AgentContext(
            load_memory=True,
            system_message_suffix=build_system_suffix(self.cfg.persona_file, workspace),
        )
        return Agent(llm=llm, tools=tools, agent_context=context)


def _conversation_id(workspace: Path, fresh: bool) -> uuid.UUID:
    marker = workspace / CONVERSATION_FILE
    if not fresh and marker.exists():
        try:
            return uuid.UUID(marker.read_text(encoding="utf-8").strip())
        except (OSError, ValueError):
            pass
    value = uuid.uuid4()
    marker.write_text(str(value), encoding="utf-8")
    return value
