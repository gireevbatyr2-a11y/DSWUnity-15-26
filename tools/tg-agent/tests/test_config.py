import pytest

from tg_agent.config import Config


def test_requires_token():
    with pytest.raises(ValueError, match="TELEGRAM_BOT_TOKEN"):
        Config.from_env({"LLM_MODEL": "m", "LLM_API_KEY": "k"})


def test_requires_allowlist_or_everyone():
    with pytest.raises(ValueError, match="ALLOWED_USER_IDS"):
        Config.from_env({"TELEGRAM_BOT_TOKEN": "t", "LLM_MODEL": "m", "LLM_API_KEY": "k"})


def test_parses_ids_and_flags():
    cfg = Config.from_env(
        {
            "TELEGRAM_BOT_TOKEN": "t",
            "LLM_MODEL": "m",
            "LLM_API_KEY": "k",
            "ALLOWED_USER_IDS": "111, 222;333",
            "AGENT_TOOLS": "terminal, grep",
        }
    )
    assert cfg.allowed_users == frozenset({111, 222, 333})
    assert cfg.tools == ("terminal", "grep")
    assert cfg.may_talk_to(222)
    assert not cfg.may_talk_to(444)


def test_everyone_flag():
    cfg = Config.from_env(
        {"TELEGRAM_BOT_TOKEN": "t", "LLM_MODEL": "m", "LLM_API_KEY": "k", "ALLOW_EVERYONE": "1"}
    )
    assert cfg.may_talk_to(999)


def test_base_url_without_key_is_allowed():
    cfg = Config.from_env(
        {
            "TELEGRAM_BOT_TOKEN": "t",
            "LLM_MODEL": "m",
            "LLM_BASE_URL": "http://localhost:11434/v1",
            "ALLOW_EVERYONE": "1",
        }
    )
    assert cfg.llm_base_url == "http://localhost:11434/v1"
