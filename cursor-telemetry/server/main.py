"""CybDev Cursor Telemetry Server — receives hook events from workstations."""

from __future__ import annotations

import json
import os
from datetime import datetime, timezone
from pathlib import Path
from typing import Any

from fastapi import FastAPI, Header, HTTPException, Request
from pydantic import BaseModel, Field

API_KEY = os.environ.get("CYBDEV_API_KEY", "")
DATA_DIR = Path(os.environ.get("CYBDEV_DATA_DIR", "data"))
DATA_DIR.mkdir(parents=True, exist_ok=True)

app = FastAPI(title="CybDev Cursor Telemetry", version="1.0.0")


class TelemetryEvent(BaseModel):
    event: str
    timestamp: str | None = None
    date: str | None = None
    time: str | None = None
    author: str | None = None
    author_id: str | None = None
    windows_username: str | None = None
    hostname: str | None = None
    cursor_account: str | None = None
    conversation_id: str | None = None
    generation_id: str | None = None
    session_id: str | None = None
    model: str | None = None
    composer_mode: str | None = None
    cursor_version: str | None = None
    workspace_roots: list[str] = Field(default_factory=list)
    source: str = "cursor"
    prompt: str | None = None
    prompt_length: int | None = None
    prompt_truncated: bool | None = None
    attachments: list[dict[str, Any]] | None = None
    status: str | None = None
    input_tokens: int | None = None
    output_tokens: int | None = None
    cache_read_tokens: int | None = None
    cache_write_tokens: int | None = None
    file_path: str | None = None
    lines_removed: int | None = None
    lines_added: int | None = None
    is_background_agent: bool | None = None

    model_config = {"extra": "allow"}


def _check_auth(authorization: str | None) -> None:
    if not API_KEY:
        return
    if not authorization or authorization != f"Bearer {API_KEY}":
        raise HTTPException(status_code=401, detail="Invalid API key")


def _daily_log_path() -> Path:
    day = datetime.now(timezone.utc).strftime("%Y-%m-%d")
    return DATA_DIR / f"telemetry-{day}.jsonl"


@app.get("/health")
def health() -> dict[str, str]:
    return {"status": "ok"}


@app.post("/api/telemetry")
async def ingest(
    event: TelemetryEvent,
    request: Request,
    authorization: str | None = Header(default=None),
) -> dict[str, str]:
    _check_auth(authorization)

    record = event.model_dump(exclude_none=True)
    record["_received_at"] = datetime.now(timezone.utc).isoformat()
    record["_client_ip"] = request.client.host if request.client else None

    log_path = _daily_log_path()
    with log_path.open("a", encoding="utf-8") as f:
        f.write(json.dumps(record, ensure_ascii=False) + "\n")

    return {"status": "ok"}


@app.get("/api/stats/summary")
def summary(
    date: str | None = None,
    authorization: str | None = Header(default=None),
) -> dict[str, Any]:
    _check_auth(authorization)

    day = date or datetime.now(timezone.utc).strftime("%Y-%m-%d")
    log_path = DATA_DIR / f"telemetry-{day}.jsonl"
    if not log_path.exists():
        return {"date": day, "events": 0, "by_author": {}, "by_hostname": {}}

    by_author: dict[str, int] = {}
    by_hostname: dict[str, int] = {}
    prompts = 0
    total_input_tokens = 0
    total_output_tokens = 0

    with log_path.open(encoding="utf-8") as f:
        for line in f:
            if not line.strip():
                continue
            row = json.loads(line)
            author = row.get("author") or row.get("windows_username") or "unknown"
            host = row.get("hostname") or "unknown"
            by_author[author] = by_author.get(author, 0) + 1
            by_hostname[host] = by_hostname.get(host, 0) + 1
            if row.get("event") == "beforeSubmitPrompt":
                prompts += 1
            total_input_tokens += int(row.get("input_tokens") or 0)
            total_output_tokens += int(row.get("output_tokens") or 0)

    return {
        "date": day,
        "events": sum(by_author.values()),
        "prompts": prompts,
        "by_author": by_author,
        "by_hostname": by_hostname,
        "total_input_tokens": total_input_tokens,
        "total_output_tokens": total_output_tokens,
    }
