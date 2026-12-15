"""Long-polling Telegram front-end for an OpenHands agent."""

from __future__ import annotations

import asyncio
import contextlib
import logging
import os
import sys
import traceback
from pathlib import Path

from openhands.sdk import LLM

from .config import Config
from .formatting import chunks, to_html, to_telegram_chunks
from .sessions import ChatSession, SessionManager
from .telegram import Telegram, TelegramError

log = logging.getLogger("tg_agent")

COMMANDS = [
    ("start", "как пользоваться"),
    ("new", "начать новый диалог (сброс контекста)"),
    ("stop", "остановить текущую задачу"),
    ("status", "модель, воркспейс, состояние"),
    ("files", "что лежит в воркспейсе"),
    ("get", "скачать файл: /get path/to/file"),
    ("model", "сменить модель: /model anthropic/claude-sonnet-4-5"),
    ("whoami", "ваш user id (для ALLOWED_USER_IDS)"),
]

HELP = """<b>Агент на связи.</b>

Пиши задачу обычным текстом — я работаю в своём воркспейсе: терминал, файлы, поиск, память.
Файл/фото пришли документом — заберу в <code>uploads/</code> и посмотрю.

/new — сброс контекста
/stop — остановить
/status — состояние
/files — содержимое воркспейса
/get path — забрать файл
/model name — сменить модель
/whoami — твой id
"""


async def main() -> None:
    logging.basicConfig(
        level=os.getenv("LOG_LEVEL", "INFO").upper(),
        format="%(asctime)s %(levelname)s %(name)s: %(message)s",
    )
    cfg = Config.from_env()
    bot = Telegram(cfg.bot_token)
    manager = SessionManager(cfg)

    offset_file = Path(".tg_offset")
    offset = int(offset_file.read_text().strip() or 0) if offset_file.exists() else 0
    semaphore = asyncio.Semaphore(cfg.max_parallel_chats)
    chat_locks: dict[int, asyncio.Lock] = {}
    running: dict[int, asyncio.Task] = {}

    await bot.set_commands(COMMANDS)
    me = await bot.call("getMe")
    log.info("bot @%s up; model=%s; workspaces=%s", me.get("username"), cfg.llm_model, cfg.workspace_root)

    def lock_for(chat_id: int) -> asyncio.Lock:
        if chat_id not in chat_locks:
            chat_locks[chat_id] = asyncio.Lock()
        return chat_locks[chat_id]

    while True:
        try:
            updates = await bot.get_updates(offset)
        except (TelegramError, asyncio.TimeoutError, OSError) as exc:
            log.warning("poll failed: %s", exc)
            await asyncio.sleep(3)
            continue

        for update in updates:
            offset = max(offset, int(update.get("update_id", 0)) + 1)
            with contextlib.suppress(OSError):
                offset_file.write_text(str(offset))
            message = update.get("message") or update.get("edited_message")
            if not message:
                continue
            chat_id = int(message["chat"]["id"])
            user_id = int(message.get("from", {}).get("id", 0))

            if not cfg.may_talk_to(user_id):
                log.warning("rejected user %s (chat %s)", user_id, chat_id)
                await bot.send_message(
                    chat_id,
                    f"Доступа нет. Твой user id: <code>{user_id}</code> — добавь его в ALLOWED_USER_IDS.",
                )
                continue

            task = running.get(chat_id)
            if task and not task.done():
                await bot.send_message(chat_id, "Ещё работаю над прошлой задачей. /stop — прервать.")
                continue

            running[chat_id] = asyncio.create_task(
                _dispatch(bot, manager, cfg, semaphore, lock_for(chat_id), chat_id, user_id, message)
            )


async def _dispatch(
    bot: Telegram,
    manager: SessionManager,
    cfg: Config,
    semaphore: asyncio.Semaphore,
    chat_lock: asyncio.Lock,
    chat_id: int,
    user_id: int,
    message: dict,
) -> None:
    async with chat_lock, semaphore:
        try:
            await _handle_message(bot, manager, cfg, chat_id, user_id, message)
        except Exception:  # noqa: BLE001 - a bad turn must not kill the bot
            log.exception("turn failed")
            tail = traceback.format_exc()[-1200:]
            with contextlib.suppress(TelegramError):
                await bot.send_message(chat_id, f"<b>Ошибка</b>\n<pre>{_esc(tail)}</pre>")


async def _handle_message(
    bot: Telegram,
    manager: SessionManager,
    cfg: Config,
    chat_id: int,
    user_id: int,
    message: dict,
) -> None:
    text = (message.get("text") or message.get("caption") or "").strip()

    if text.startswith("/"):
        await _command(bot, manager, cfg, chat_id, user_id, text)
        return

    upload_note = await _collect_upload(bot, manager, chat_id, message)
    prompt = text or upload_note
    if upload_note and text:
        prompt = f"{text}\n\n{upload_note}"
    if not prompt:
        return

    session = manager.get(chat_id)
    await _run_turn(bot, cfg, session, prompt, message.get("message_id"))


async def _collect_upload(bot: Telegram, manager: SessionManager, chat_id: int, message: dict) -> str:
    document = message.get("document") or message.get("video") or message.get("audio")
    photo = message.get("photo")
    if not document and not photo:
        return ""
    session = manager.get(chat_id)
    if document:
        file_id, name = document["file_id"], document.get("file_name") or f"file_{file_id}"
    else:
        best = photo[-1]
        file_id, name = best["file_id"], f"photo_{file_id}.jpg"
    target = session.workspace / "uploads" / Path(name).name
    await bot.download(file_id, target)
    size = target.stat().st_size
    return f"[вложение] {target} ({size} байт)"


async def _command(
    bot: Telegram,
    manager: SessionManager,
    cfg: Config,
    chat_id: int,
    user_id: int,
    text: str,
) -> None:
    name, _, argument = text.partition(" ")
    name = name.lstrip("/").split("@")[0].lower()
    argument = argument.strip()

    if name in {"start", "help"}:
        await bot.send_message(chat_id, HELP)
        return

    if name == "whoami":
        await bot.send_message(chat_id, f"user_id: <code>{user_id}</code>\nchat_id: <code>{chat_id}</code>")
        return

    if name == "new":
        manager.reset(chat_id)
        await bot.send_message(chat_id, "Контекст сброшен, воркспейс на месте.")
        return

    session = manager.get(chat_id)

    if name == "stop":
        session.pause()
        await bot.send_message(chat_id, "Останавливаю.")
        return

    if name == "status":
        await bot.send_message(chat_id, _status_text(session, cfg))
        return

    if name == "files":
        await bot.send_message(chat_id, _files_text(session.workspace))
        return

    if name == "get":
        await _send_file(bot, chat_id, session.workspace, argument)
        return

    if name == "model":
        if not argument:
            await bot.send_message(chat_id, "Формат: /model provider/model")
            return
        session.conversation.switch_llm(
            LLM(model=argument, api_key=cfg.llm_api_key or None, base_url=cfg.llm_base_url, stream=True)
        )
        await bot.send_message(chat_id, f"Модель: <code>{_esc(argument)}</code>")
        return

    await bot.send_message(chat_id, "Неизвестная команда. /start")


def _status_text(session: ChatSession, cfg: Config) -> str:
    return (
        f"<b>Статус</b>\n"
        f"модель: <code>{_esc(cfg.llm_model)}</code>\n"
        f"conversation: <code>{session.conversation_id}</code>\n"
        f"воркспейс: <code>{_esc(str(session.workspace))}</code>\n"
        f"событий: {len(session.conversation.state.events)}"
    )


def _files_text(workspace: Path) -> str:
    entries = sorted(workspace.iterdir(), key=lambda p: (p.is_file(), p.name))
    if not entries:
        return "Пусто."
    lines = []
    for path in entries[:60]:
        if path.name.startswith(".") or path.name == "conversations":
            continue
        if path.is_dir():
            lines.append(f"📁 {_esc(path.name)}/")
        else:
            lines.append(f"📄 {_esc(path.name)} — {path.stat().st_size} Б")
    return "<b>Воркспейс</b>\n" + "\n".join(lines or ["Пусто."])


async def _send_file(bot: Telegram, chat_id: int, workspace: Path, argument: str) -> None:
    if not argument:
        await bot.send_message(chat_id, "Формат: /get path/to/file")
        return
    target = (workspace / argument).resolve()
    if workspace.resolve() not in target.parents and target != workspace.resolve():
        await bot.send_message(chat_id, "Только внутри воркспейса.")
        return
    if not target.is_file():
        await bot.send_message(chat_id, f"Нет такого файла: <code>{_esc(argument)}</code>")
        return
    if target.stat().st_size > 50 * 1024 * 1024:
        await bot.send_message(chat_id, "Файл больше 50 МБ — Telegram не примет.")
        return
    await bot.send_document(chat_id, target)


async def _run_turn(
    bot: Telegram,
    cfg: Config,
    session: ChatSession,
    prompt: str,
    reply_to: int | None,
) -> None:
    session.live.reset()
    status = await bot.send_message(session.chat_id, "⏳ работаю…", reply_to=reply_to)
    status_id = int(status.get("message_id", 0))

    async def drive() -> None:
        await asyncio.to_thread(_send_and_run, session, prompt)

    task = asyncio.create_task(drive())
    interval = max(0.3, 1.0 / max(cfg.edits_per_second, 0.1))
    last_render = ""
    while not task.done():
        await asyncio.sleep(interval)
        with contextlib.suppress(TelegramError):
            await bot.typing(session.chat_id)
        render = _render_progress(session)
        if render and render != last_render and status_id:
            last_render = render
            with contextlib.suppress(TelegramError):
                await bot.edit_message(session.chat_id, status_id, render)

    error = task.exception()
    if error is not None:
        log.error("agent run failed", exc_info=error)
        with contextlib.suppress(TelegramError):
            await bot.edit_message(
                session.chat_id,
                status_id,
                f"<b>Ошибка</b>\n<pre>{_esc(str(error)[:1500])}</pre>",
            )
        return

    answer = session.last_agent_text().strip() or "Готово."
    pieces = to_telegram_chunks(answer)
    if status_id:
        with contextlib.suppress(TelegramError):
            await bot.edit_message(session.chat_id, status_id, pieces[0] if pieces else "Готово.")
    for piece in pieces[1:]:
        await bot.send_message(session.chat_id, piece)


def _send_and_run(session: ChatSession, prompt: str) -> None:
    session.conversation.send_message(prompt)
    session.conversation.run()


def _render_progress(session: ChatSession) -> str:
    text, tool, actions = session.live.snapshot()
    head = f"⏳ <b>{_esc(tool)}</b> · шаг {actions}" if tool else "⏳ работаю…"
    tail = _balanced(text.strip()[-900:])
    if not tail:
        return head
    return f"{head}\n\n{to_html(tail)}"


def _balanced(tail: str) -> str:
    """Drop an unclosed code fence: a half-open <pre> makes Telegram reject the edit."""
    if tail.count("```") % 2:
        cut = tail.rfind("```")
        return tail[:cut].rstrip()
    return tail


def _esc(text: str) -> str:
    return text.replace("&", "&amp;").replace("<", "&lt;").replace(">", "&gt;")


if __name__ == "__main__":
    try:
        asyncio.run(main())
    except KeyboardInterrupt:
        sys.exit(0)
