# tg-agent — свой Telegram-агент с руками

Бот для Telegram, внутри которого работает настоящий агент: терминал, файлы,
поиск, память, персистентность между перезапусками. Не «чат с LLM», а исполнитель:
получил задачу — сделал, проверил, отчитался.

## Что за @zakadeep_bot

Публичная страница бота (`t.me/zakadeep_bot`) отдаёт только витрину: «Zaka AI»,
описание «无限制版AI 人工智能» и ~448 654 месячных пользователей. Внутренностей
не видно никому, кроме владельца — это закрытый сервис.

По устройству такие боты однотипны: Telegram Bot API + очередь + LLM с
«раскрепощённым» системным промптом. Магии там нет — вся разница в промпте,
модели и в том, дают ли боту инструменты. Этот проект даёт инструменты.

## Что умеет

- **Терминал** — реальные команды в воркспейсе чата.
- **Файлы** — чтение/запись/правка, поиск (`glob`, `grep`).
- **Память** — двухуровневая (`MEMORY.md` + дневные логи), подгружается в промпт.
- **Персистентность** — история диалога переживает рестарт (`persistence_dir`).
- **Вложения** — документ/фото от тебя падает в `uploads/` и агент его видит.
- **Выдача файлов** — `/get path` присылает файл обратно в чат.
- **Живой прогресс** — сообщение-статус обновляется по ходу работы: какой
  инструмент, какой шаг, что уже написано.
- **Стоп** — `/stop` прерывает текущую задачу.

## Устройство

```
tg_agent/
  config.py      env -> Config, allowlist, валидация
  telegram.py    тонкий async-клиент Bot API (long poll, edit, файлы, 429)
  formatting.py  markdown -> Telegram HTML, нарезка под 4096
  persona.py     системный промпт: persona.md + правила мессенджера
  sessions.py    chat_id -> workspace + LLM + tools + Conversation (SDK)
  main.py        поллинг, команды, очередь, прогресс, ответы
```

Агент — это OpenHands SDK: `Agent(llm, tools, agent_context)` +
`Conversation(workspace, persistence_dir, conversation_id)`. Инструменты
берутся из `openhands-tools` (`terminal`, `file_editor`, `task_tracker`,
`glob`, `grep`).

Один чат = один воркспейс (`workspaces/chat_<id>`) = одна беседа с
фиксированным `conversation_id`. `/new` создаёт новый id, воркспейс остаётся.

## Установка

```bash
cd tools/tg-agent
python3 -m venv .venv && . .venv/bin/activate
pip install -r requirements.txt
cp .env.example .env
```

1. `@BotFather` → `/newbot` → токен в `TELEGRAM_BOT_TOKEN`.
2. Запусти бота, напиши ему `/whoami` — он ответит твоим `user_id`.
3. Впиши этот id в `ALLOWED_USER_IDS` и перезапусти.

```bash
./run.sh
```

`ALLOW_EVERYONE=1` не ставь: бот выполняет shell-команды, доступ = доступ к машине.

### LLM

Любой OpenAI-совместимый эндпоинт:

```dotenv
LLM_MODEL=anthropic/claude-sonnet-4-5
LLM_API_KEY=sk-...
# LLM_BASE_URL=https://openrouter.ai/api/v1
```

Локальная модель через Ollama тоже работает: `LLM_MODEL=openai/qwen2.5-coder:32b`,
`LLM_BASE_URL=http://localhost:11434/v1`, ключ любой.

### Docker

```bash
docker compose up -d --build
docker compose logs -f
```

Данные в `./data`, персона — `./persona.md` (монтируется только на чтение).

### systemd

```bash
sudo useradd -r -m tgagent
sudo cp -r . /opt/tg-agent && sudo chown -R tgagent /opt/tg-agent
sudo cp tg_agent.service /etc/systemd/system/
sudo systemctl enable --now tg_agent
```

## Команды

| Команда | Что делает |
|---|---|
| `/start` | справка |
| `/new` | новый диалог, контекст сброшен |
| `/stop` | прервать текущую задачу |
| `/status` | модель, conversation id, воркспейс |
| `/files` | что лежит в воркспейсе |
| `/get path` | прислать файл из воркспейса |
| `/model name` | сменить модель на лету |
| `/whoami` | твой user id |

## Память

Включена (`AgentContext(load_memory=True)`). Агент сам ведёт:

- `workspaces/chat_<id>/.openhands/memory/MEMORY.md` — короткий индекс фактов;
- `~/.openhands/memory/` — то, что общее для всех чатов.

Индекс попадает в системный промпт в начале каждого диалога, поэтому он должен
оставаться коротким: подробности — в дневные логи, они читаются по требованию.

## Персона

`PERSONA_FILE=./persona.md`. Внутри — характер и правила. Правь свободно: это
обычный текст, который подставляется в системный промпт перед правилами
мессенджера. Пустой/отсутствующий файл — просто базовые правила.

## Безопасность

- **Allowlist обязателен.** Пустой `ALLOWED_USER_IDS` без `ALLOW_EVERYONE=1` —
  бот не стартует.
- Бот выполняет команды от имени своего пользователя. Запускай не от root, в
  Docker — с `cap_drop` и без доступа к хосту.
- Токен и ключи живут в `.env` (в `.gitignore`). Утёк — `@BotFather` → `/revoke`.
- `/get` не выходит за пределы воркспейса (проверка через `resolve()`).
- Агент пишет логи в stdout; в чат уходят только ошибки с обрезанным трейсбеком.

## Расширение

- **Инструменты**: добавь имя в `AGENT_TOOLS` и класс в `TOOL_CLASSES`
  (`sessions.py`). Есть `browser_use`, `apply_patch`, `task`, `delegate`.
- **Навыки**: положи `SKILL.md` в `.agents/skills/` воркспейса — SDK их подхватит.
- **MCP**: `Conversation(..., mcp_tool_provider=...)` или плагины SDK.

## Проверка

```bash
PYTHONPATH=. python3 -m pytest -q
```

20 тестов: конфиг, форматирование, нарезка, маршрутизация команд, защита `/get`
от выхода за воркспейс, сборка агента и беседы без сети, стабильность
`conversation_id` и сброс по `/new`.
