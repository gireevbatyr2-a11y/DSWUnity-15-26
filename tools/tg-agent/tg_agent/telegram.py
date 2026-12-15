"""Thin async client for the Telegram Bot API (long polling, files, edits)."""

from __future__ import annotations

import asyncio
from pathlib import Path

import httpx

API = "https://api.telegram.org"
FILE_API = "https://api.telegram.org/file"


class TelegramError(RuntimeError):
    def __init__(self, method: str, description: str, code: int | None = None) -> None:
        super().__init__(f"{method}: {description} (code={code})")
        self.method = method
        self.description = description
        self.code = code


class Telegram:
    def __init__(self, token: str, timeout: float = 90.0) -> None:
        self._token = token
        self._client = httpx.AsyncClient(timeout=httpx.Timeout(timeout, connect=15.0))

    async def close(self) -> None:
        await self._client.aclose()

    async def call(self, method: str, **params) -> dict:
        for attempt in range(3):
            response = await self._client.post(f"{API}/bot{self._token}/{method}", json=params)
            payload = _json(response)
            if response.status_code == 429:
                await asyncio.sleep(float(payload.get("parameters", {}).get("retry_after", 3)))
                continue
            if not payload.get("ok"):
                description = str(payload.get("description", "unknown error"))
                if response.status_code >= 500 and attempt < 2:
                    await asyncio.sleep(1.5 * (attempt + 1))
                    continue
                raise TelegramError(method, description, response.status_code)
            return payload.get("result", {})
        raise TelegramError(method, "retries exhausted", 429)

    async def get_updates(self, offset: int, timeout: int = 50) -> list[dict]:
        result = await self.call(
            "getUpdates",
            offset=offset,
            timeout=timeout,
            allowed_updates=["message", "edited_message"],
        )
        return list(result or [])

    async def send_message(
        self,
        chat_id: int,
        text: str,
        parse_mode: str | None = "HTML",
        reply_to: int | None = None,
        disable_preview: bool = True,
    ) -> dict:
        params: dict = {
            "chat_id": chat_id,
            "text": text,
            "link_preview_options": {"is_disabled": disable_preview},
        }
        if parse_mode:
            params["parse_mode"] = parse_mode
        if reply_to:
            params["reply_parameters"] = {"message_id": reply_to, "allow_sending_without_reply": True}
        return await self.call("sendMessage", **params)

    async def edit_message(self, chat_id: int, message_id: int, text: str) -> dict:
        return await self.call(
            "editMessageText",
            chat_id=chat_id,
            message_id=message_id,
            text=text,
            parse_mode="HTML",
            link_preview_options={"is_disabled": True},
        )

    async def delete_message(self, chat_id: int, message_id: int) -> None:
        try:
            await self.call("deleteMessage", chat_id=chat_id, message_id=message_id)
        except TelegramError:
            pass

    async def typing(self, chat_id: int) -> None:
        try:
            await self.call("sendChatAction", chat_id=chat_id, action="typing")
        except TelegramError:
            pass

    async def send_document(self, chat_id: int, path: Path, caption: str = "") -> dict:
        data = {"chat_id": str(chat_id)}
        if caption:
            data["caption"] = caption[:1000]
        with path.open("rb") as handle:
            response = await self._client.post(
                f"{API}/bot{self._token}/sendDocument",
                data=data,
                files={"document": (path.name, handle, "application/octet-stream")},
            )
        payload = _json(response)
        if not payload.get("ok"):
            raise TelegramError("sendDocument", str(payload.get("description")), response.status_code)
        return payload.get("result", {})

    async def download(self, file_id: str, destination: Path) -> Path:
        info = await self.call("getFile", file_id=file_id)
        remote = info.get("file_path")
        if not remote:
            raise TelegramError("getFile", "no file_path in response")
        destination.parent.mkdir(parents=True, exist_ok=True)
        url = f"{FILE_API}/bot{self._token}/{remote}"
        async with self._client.stream("GET", url) as response:
            response.raise_for_status()
            with destination.open("wb") as handle:
                async for block in response.aiter_bytes(65536):
                    handle.write(block)
        return destination

    async def set_commands(self, commands: list[tuple[str, str]]) -> None:
        await self.call(
            "setMyCommands",
            commands=[{"command": name, "description": desc} for name, desc in commands],
        )


def _json(response: httpx.Response) -> dict:
    try:
        return response.json()
    except ValueError:
        return {"ok": False, "description": response.text[:200]}
