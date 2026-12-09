"""SQLite persistence for mails, decisions, runs, approvals and caches."""

import json
import sqlite3
import threading
import uuid
from datetime import UTC, datetime, timedelta
from functools import wraps
from pathlib import Path
from typing import Literal

from pydantic import BaseModel

from pigeon.swarm.schema import Category, Decision, MailItem

SCHEMA = """
CREATE TABLE IF NOT EXISTS mails (
    id TEXT PRIMARY KEY,
    date TEXT NOT NULL,
    data TEXT NOT NULL
);
CREATE TABLE IF NOT EXISTS decisions (
    mail_id TEXT PRIMARY KEY,
    run_id TEXT,
    category TEXT NOT NULL,
    priority INTEGER NOT NULL,
    flag_today INTEGER NOT NULL,
    data TEXT NOT NULL,
    applied INTEGER NOT NULL DEFAULT 0
);
CREATE TABLE IF NOT EXISTS runs (
    seq INTEGER PRIMARY KEY AUTOINCREMENT,
    id TEXT UNIQUE NOT NULL,
    started_at TEXT NOT NULL,
    finished_at TEXT,
    dry_run INTEGER NOT NULL,
    status TEXT NOT NULL,
    digest TEXT NOT NULL DEFAULT ''
);
CREATE TABLE IF NOT EXISTS approvals (
    id INTEGER PRIMARY KEY AUTOINCREMENT,
    mail_id TEXT NOT NULL,
    kind TEXT NOT NULL,
    reasons TEXT NOT NULL,
    status TEXT NOT NULL,
    created_at TEXT NOT NULL,
    resolved_at TEXT
);
CREATE TABLE IF NOT EXISTS action_log (
    id INTEGER PRIMARY KEY AUTOINCREMENT,
    mail_id TEXT NOT NULL,
    action TEXT NOT NULL,
    status TEXT NOT NULL,
    detail TEXT NOT NULL,
    at TEXT NOT NULL
);
CREATE TABLE IF NOT EXISTS sent_cache (addr TEXT PRIMARY KEY, has_sent INTEGER NOT NULL);
CREATE TABLE IF NOT EXISTS unsubscribed_senders (addr TEXT PRIMARY KEY, at TEXT NOT NULL);
CREATE TABLE IF NOT EXISTS chat_sessions (mail_id TEXT PRIMARY KEY, session_id TEXT NOT NULL);
"""


def _now() -> datetime:
    return datetime.now(UTC)


def _ts(dt: datetime) -> str:
    if dt.tzinfo is None:
        dt = dt.replace(tzinfo=UTC)
    return dt.astimezone(UTC).isoformat()


def _dt(s: str | None) -> datetime | None:
    return datetime.fromisoformat(s) if s else None


class RunRecord(BaseModel):
    id: str
    started_at: datetime
    finished_at: datetime | None
    dry_run: bool
    status: str
    digest: str


class Approval(BaseModel):
    id: int
    mail_id: str
    kind: Literal["delete", "unsubscribe"]
    reasons: list[str]
    status: str
    created_at: datetime
    resolved_at: datetime | None


class ActionRecord(BaseModel):
    id: int
    mail_id: str
    action: str
    status: Literal["ok", "failed", "skipped"]
    detail: str
    at: datetime


def _locked(fn):
    """Serialize DB access: one sqlite connection is shared across threads."""

    @wraps(fn)
    def wrapper(self, *args, **kwargs):
        with self._lock:
            return fn(self, *args, **kwargs)

    return wrapper


class Store:
    def __init__(self, path: Path):
        self._lock = threading.RLock()
        self.db = sqlite3.connect(str(path), check_same_thread=False)
        self.db.row_factory = sqlite3.Row
        self.db.executescript(SCHEMA)
        cols = {r["name"] for r in self.db.execute("PRAGMA table_info(decisions)")}
        if "applied" not in cols:
            self.db.execute("ALTER TABLE decisions ADD COLUMN applied INTEGER NOT NULL DEFAULT 0")
        self.db.commit()

    # mails
    @_locked
    def upsert_mail(self, m: MailItem) -> None:
        self.db.execute(
            "INSERT INTO mails (id, date, data) VALUES (?, ?, ?) "
            "ON CONFLICT(id) DO UPDATE SET date=excluded.date, data=excluded.data",
            (m.id, _ts(m.date), m.model_dump_json()),
        )
        self.db.commit()

    @_locked
    def get_mail(self, id: str) -> MailItem | None:
        row = self.db.execute("SELECT data FROM mails WHERE id=?", (id,)).fetchone()
        return MailItem.model_validate_json(row["data"]) if row else None

    @_locked
    def has_any_mail(self) -> bool:
        return self.db.execute("SELECT 1 FROM mails LIMIT 1").fetchone() is not None

    @_locked
    def list_undecided_mails(self, limit: int) -> list[MailItem]:
        """Stored mails without a decision, newest first (oldest last)."""
        rows = self.db.execute(
            "SELECT m.data FROM mails m LEFT JOIN decisions d ON d.mail_id = m.id "
            "WHERE d.mail_id IS NULL ORDER BY m.date DESC LIMIT ?",
            (limit,),
        )
        return [MailItem.model_validate_json(r["data"]) for r in rows]

    @_locked
    def is_decided(self, mail_id: str) -> bool:
        return (
            self.db.execute("SELECT 1 FROM decisions WHERE mail_id=?", (mail_id,)).fetchone()
            is not None
        )

    # runs
    @_locked
    def start_run(self, dry_run: bool) -> str:
        run_id = uuid.uuid4().hex
        self.db.execute(
            "INSERT INTO runs (id, started_at, dry_run, status) VALUES (?, ?, ?, 'running')",
            (run_id, _ts(_now()), int(dry_run)),
        )
        self.db.commit()
        return run_id

    @_locked
    def finish_run(self, run_id: str, status: str, digest: str) -> None:
        self.db.execute(
            "UPDATE runs SET finished_at=?, status=?, digest=? WHERE id=?",
            (_ts(_now()), status, digest, run_id),
        )
        self.db.commit()

    @_locked
    def has_running_run(self, max_age_hours: int = 2) -> bool:
        """A run still 'running' that started within max_age_hours (older ones are stale)."""
        cutoff = _ts(_now() - timedelta(hours=max_age_hours))
        return (
            self.db.execute(
                "SELECT 1 FROM runs WHERE status='running' AND started_at >= ? LIMIT 1", (cutoff,)
            ).fetchone()
            is not None
        )

    @_locked
    def last_ok_live_run_started_at(self) -> datetime | None:
        r = self.db.execute(
            "SELECT started_at FROM runs WHERE dry_run=0 AND status='ok' ORDER BY seq DESC LIMIT 1"
        ).fetchone()
        return _dt(r["started_at"]) if r else None

    @_locked
    def has_live_run(self) -> bool:
        return (
            self.db.execute(
                "SELECT 1 FROM runs WHERE dry_run=0 AND status='ok' LIMIT 1"
            ).fetchone()
            is not None
        )

    @_locked
    def latest_run(self) -> RunRecord | None:
        return self._run(self.db.execute("SELECT * FROM runs ORDER BY seq DESC LIMIT 1").fetchone())

    @_locked
    def latest_finished_run(self) -> RunRecord | None:
        """The newest run that is no longer running."""
        return self._run(
            self.db.execute(
                "SELECT * FROM runs WHERE status != 'running' ORDER BY seq DESC LIMIT 1"
            ).fetchone()
        )

    @staticmethod
    def _run(r: sqlite3.Row | None) -> RunRecord | None:
        if not r:
            return None
        return RunRecord(
            id=r["id"],
            started_at=_dt(r["started_at"]),
            finished_at=_dt(r["finished_at"]),
            dry_run=bool(r["dry_run"]),
            status=r["status"],
            digest=r["digest"],
        )

    # decisions
    @_locked
    def save_decision(self, run_id: str, d: Decision) -> None:
        self.db.execute(
            "INSERT INTO decisions (mail_id, run_id, category, priority, flag_today, data) "
            "VALUES (?, ?, ?, ?, ?, ?) ON CONFLICT(mail_id) DO UPDATE SET "
            "run_id=excluded.run_id, category=excluded.category, priority=excluded.priority, "
            "flag_today=excluded.flag_today, data=excluded.data",
            (
                d.mail_id,
                run_id,
                str(d.category),
                d.priority,
                int(d.flag_today),
                d.model_dump_json(),
            ),
        )
        self.db.commit()

    @_locked
    def mark_undecided(self, run_id: str, mail_id: str) -> None:
        self.db.execute("DELETE FROM decisions WHERE mail_id=?", (mail_id,))
        self.db.commit()

    @_locked
    def mark_applied(self, mail_id: str) -> None:
        self.db.execute("UPDATE decisions SET applied=1 WHERE mail_id=?", (mail_id,))
        self.db.commit()

    @_locked
    def list_unapplied_decisions(self) -> list[tuple[MailItem, Decision]]:
        rows = self.db.execute(
            "SELECT m.data AS mail, d.data AS decision FROM decisions d "
            "JOIN mails m ON m.id = d.mail_id WHERE d.applied = 0 ORDER BY m.date"
        )
        return [
            (MailItem.model_validate_json(r["mail"]), Decision.model_validate_json(r["decision"]))
            for r in rows
        ]

    @_locked
    def get_decision(self, mail_id: str) -> Decision | None:
        row = self.db.execute("SELECT data FROM decisions WHERE mail_id=?", (mail_id,)).fetchone()
        return Decision.model_validate_json(row["data"]) if row else None

    @_locked
    def list_mails(
        self,
        flagged: bool | None = None,
        category: Category | None = None,
        since: datetime | None = None,
    ) -> list[tuple[MailItem, Decision | None]]:
        sql = (
            "SELECT m.data AS mail, d.data AS decision FROM mails m "
            "LEFT JOIN decisions d ON d.mail_id = m.id WHERE 1=1"
        )
        args: list = []
        if flagged is not None:
            sql += " AND d.flag_today = ?"
            args.append(int(flagged))
        if category is not None:
            sql += " AND d.category = ?"
            args.append(str(category))
        if since is not None:
            sql += " AND m.date >= ?"
            args.append(_ts(since))
        sql += " ORDER BY d.priority IS NULL, d.priority DESC, m.date DESC"
        return [
            (
                MailItem.model_validate_json(r["mail"]),
                Decision.model_validate_json(r["decision"]) if r["decision"] else None,
            )
            for r in self.db.execute(sql, args)
        ]

    # approvals
    def add_approval(
        self, mail_id: str, kind: Literal["delete", "unsubscribe"], reasons: list[str]
    ) -> int:
        return self.ensure_approval(mail_id, kind, reasons)[0]

    @_locked
    def ensure_approval(
        self, mail_id: str, kind: Literal["delete", "unsubscribe"], reasons: list[str]
    ) -> tuple[int, bool]:
        """Return (id, created). One approval per (mail, kind), whatever its status:
        a resolved approval is never recreated."""
        row = self.db.execute(
            "SELECT id FROM approvals WHERE mail_id=? AND kind=? ORDER BY id LIMIT 1",
            (mail_id, kind),
        ).fetchone()
        if row:
            return row["id"], False
        cur = self.db.execute(
            "INSERT INTO approvals (mail_id, kind, reasons, status, created_at) "
            "VALUES (?, ?, ?, 'pending', ?)",
            (mail_id, kind, json.dumps(reasons), _ts(_now())),
        )
        self.db.commit()
        return cur.lastrowid, True

    @staticmethod
    def _approval(r: sqlite3.Row) -> Approval:
        return Approval(
            id=r["id"],
            mail_id=r["mail_id"],
            kind=r["kind"],
            reasons=json.loads(r["reasons"]),
            status=r["status"],
            created_at=_dt(r["created_at"]),
            resolved_at=_dt(r["resolved_at"]),
        )

    @_locked
    def list_approvals(self, status: str = "pending") -> list[Approval]:
        rows = self.db.execute("SELECT * FROM approvals WHERE status=? ORDER BY id", (status,))
        return [self._approval(r) for r in rows]

    @_locked
    def get_approval(self, id: int) -> Approval | None:
        r = self.db.execute("SELECT * FROM approvals WHERE id=?", (id,)).fetchone()
        return self._approval(r) if r else None

    @_locked
    def claim_approval(self, id: int, status: Literal["approved", "rejected"]) -> bool:
        """Atomically move a pending approval to `status`; False if it was not pending."""
        cur = self.db.execute(
            "UPDATE approvals SET status=?, resolved_at=? WHERE id=? AND status='pending'",
            (status, _ts(_now()), id),
        )
        self.db.commit()
        return cur.rowcount == 1

    @_locked
    def resolve_approval(
        self, id: int, status: Literal["approved", "rejected", "done", "failed"]
    ) -> None:
        self.db.execute(
            "UPDATE approvals SET status=?, resolved_at=? WHERE id=?", (status, _ts(_now()), id)
        )
        self.db.commit()

    # action log
    @_locked
    def log_action(
        self,
        mail_id: str,
        action: str,
        status: Literal["ok", "failed", "skipped"],
        detail: str = "",
    ) -> None:
        self.db.execute(
            "INSERT INTO action_log (mail_id, action, status, detail, at) VALUES (?, ?, ?, ?, ?)",
            (mail_id, action, status, detail, _ts(_now())),
        )
        self.db.commit()

    @_locked
    def list_actions(self, limit: int = 100) -> list[ActionRecord]:
        rows = self.db.execute("SELECT * FROM action_log ORDER BY id DESC LIMIT ?", (limit,))
        return [
            ActionRecord(
                id=r["id"],
                mail_id=r["mail_id"],
                action=r["action"],
                status=r["status"],
                detail=r["detail"],
                at=_dt(r["at"]),
            )
            for r in rows
        ]

    # caches
    @_locked
    def get_sent_cache(self, addr: str) -> bool | None:
        r = self.db.execute("SELECT has_sent FROM sent_cache WHERE addr=?", (addr,)).fetchone()
        return None if r is None else bool(r["has_sent"])

    @_locked
    def set_sent_cache(self, addr: str, has_sent: bool) -> None:
        self.db.execute(
            "INSERT INTO sent_cache (addr, has_sent) VALUES (?, ?) "
            "ON CONFLICT(addr) DO UPDATE SET has_sent=excluded.has_sent",
            (addr, int(has_sent)),
        )
        self.db.commit()

    @_locked
    def was_unsubscribed(self, addr: str) -> bool:
        return (
            self.db.execute("SELECT 1 FROM unsubscribed_senders WHERE addr=?", (addr,)).fetchone()
            is not None
        )

    @_locked
    def mark_unsubscribed(self, addr: str) -> None:
        self.db.execute(
            "INSERT OR IGNORE INTO unsubscribed_senders (addr, at) VALUES (?, ?)",
            (addr, _ts(_now())),
        )
        self.db.commit()

    # chat sessions
    @_locked
    def get_chat_session(self, mail_id: str) -> str | None:
        r = self.db.execute(
            "SELECT session_id FROM chat_sessions WHERE mail_id=?", (mail_id,)
        ).fetchone()
        return r["session_id"] if r else None

    @_locked
    def set_chat_session(self, mail_id: str, session_id: str) -> None:
        self.db.execute(
            "INSERT INTO chat_sessions (mail_id, session_id) VALUES (?, ?) "
            "ON CONFLICT(mail_id) DO UPDATE SET session_id=excluded.session_id",
            (mail_id, session_id),
        )
        self.db.commit()

    @_locked
    def clear_chat_session(self, mail_id: str) -> None:
        self.db.execute("DELETE FROM chat_sessions WHERE mail_id=?", (mail_id,))
        self.db.commit()
