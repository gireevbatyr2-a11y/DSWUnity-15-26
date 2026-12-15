import asyncio
from pathlib import Path

from tg_agent.main import _files_text, _render_progress, _send_file, _status_text


class FakeBot:
    def __init__(self):
        self.messages: list[tuple[int, str]] = []
        self.documents: list[Path] = []

    async def send_message(self, chat_id, text, **kwargs):
        self.messages.append((chat_id, text))
        return {"message_id": len(self.messages)}

    async def send_document(self, chat_id, path, caption=""):
        self.documents.append(path)
        return {"message_id": 99}


class FakeLive:
    def snapshot(self):
        return "partial answer", "terminal", 3


class FakeSession:
    chat_id = 42
    workspace = Path("/tmp/ws_test")
    conversation_id = "c0ffee"
    live = FakeLive()

    class _State:
        events = [1, 2]

    class _Conv:
        state = None

    conversation = _Conv()
    conversation.state = _State()


def run(coro):
    return asyncio.run(coro)


def test_files_text_lists_files(tmp_path):
    (tmp_path / "a.txt").write_text("hi")
    (tmp_path / "sub").mkdir()
    out = _files_text(tmp_path)
    assert "a.txt" in out and "sub/" in out


def test_render_progress_has_tool_and_step():
    out = _render_progress(FakeSession())
    assert "terminal" in out and "шаг 3" in out and "partial answer" in out


def test_status_text_mentions_conversation():
    cfg = type("C", (), {"llm_model": "m"})()
    assert "c0ffee" in _status_text(FakeSession(), cfg)


def test_get_refuses_path_traversal(tmp_path):
    bot = FakeBot()
    workspace = tmp_path / "ws"
    workspace.mkdir()
    (tmp_path / "secret.txt").write_text("nope")
    run(_send_file(bot, 1, workspace, "../secret.txt"))
    assert not bot.documents
    assert "Только внутри" in bot.messages[-1][1]


def test_get_sends_file_inside_workspace(tmp_path):
    bot = FakeBot()
    workspace = tmp_path / "ws"
    workspace.mkdir()
    target = workspace / "out.bin"
    target.write_bytes(b"x")
    run(_send_file(bot, 1, workspace, "out.bin"))
    assert bot.documents == [target.resolve()]


def test_progress_drops_unclosed_fence():
    from tg_agent.main import _balanced

    assert _balanced("text\n```py\nx = 1") == "text"
    assert _balanced("text\n```py\nx = 1\n```") == "text\n```py\nx = 1\n```"
