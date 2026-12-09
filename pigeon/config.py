"""Runtime settings and model IDs for Pigeon."""

from __future__ import annotations

import dataclasses
import os
from dataclasses import dataclass
from pathlib import Path
from typing import Any, get_type_hints

from dotenv import load_dotenv

MODELS: dict[str, str] = {
    "coordinator": "claude-opus-5-5",
    "triage": "claude-haiku-5-5",
    "priority": "claude-sonnet-5-5",
    "verifier": "claude-sonnet-5-5",
    "reply": "claude-sonnet-5-5",
}

_ENV_PREFIX = "PIGEON_"


@dataclass(frozen=True)
class Settings:
    db_path: Path = Path("pigeon.db")
    ids_path: Path = Path(".pigeon_ids.json")
    token_path: Path = Path("token.json")
    credentials_path: Path = Path("credentials.json")
    lookback_hours: int = 24
    backfill_max: int = 200
    batch_size: int = 40
    body_limit: int = 2000
    ad_threshold: float = 0.9
    session_budget_cents: int = 300
    user_email: str = ""

    @classmethod
    def from_env(cls) -> Settings:
        """Build Settings from PIGEON_* environment variables (after loading .env)."""
        load_dotenv()
        hints = get_type_hints(cls)
        values: dict[str, Any] = {}
        for field in dataclasses.fields(cls):
            raw = os.environ.get(_ENV_PREFIX + field.name.upper())
            if raw is None:
                continue
            values[field.name] = hints[field.name](raw)
        return cls(**values)
