"""HTTP API consumed by the macOS app. See docs/api-contract.md."""

from __future__ import annotations

import logging
import threading
from collections.abc import Callable
from dataclasses import dataclass
from datetime import UTC, datetime, timedelta
from typing import Any

from fastapi import FastAPI, HTTPException, Query
from fastapi.concurrency import run_in_threadpool
from fastapi.middleware.trustedhost import TrustedHostMiddleware
from fastapi.responses import StreamingResponse
from pydantic import BaseModel

from pigeon.config import Settings
from pigeon.pipeline import (
    RunInProgress,
    RunSummary,
    fetch_for_run,
    resolve_approval,
    run_pipeline,
)
from pigeon.reply import save_draft
from pigeon.store import ActionRecord, Approval, Store
from pigeon.swarm.schema import Category, Decision, MailItem, Signals, UnsubscribeInfo

log = logging.getLogger(__name__)


@dataclass
class Deps:
    """Everything the endpoints need. `actions`, `swarm` and `reply` are zero-argument
    providers called only by the endpoints that use them, so the API starts (and read-only
    endpoints work) without Gmail or Anthropic being set up. A provider may raise
    HTTPException (e.g. 503). Tests inject fakes (and a fixed `now`)."""

    store: Store
    settings: Settings
    actions: Callable[[], Any]
    swarm: Callable[[], Any]
    reply: Callable[[], Any]
    fetch_mails: Callable[[], list[MailItem]]
    now: Callable[[], datetime] = lambda: datetime.now(UTC)


class MailOut(BaseModel):
    id: str
    thread_id: str
    from_name: str
    from_addr: str
    to: list[str]
    cc: list[str]
    subject: str
    date: datetime
    snippet: str
    labels: list[str]
    message_id_header: str | None = None
    list_unsubscribe: UnsubscribeInfo | None = None
    signals: Signals
    decision: Decision | None = None


class MailDetailOut(MailOut):
    body: str


class DigestOut(BaseModel):
    run_id: str
    finished_at: datetime | None
    digest: str
    flagged: list[MailOut]


class ApprovalIn(BaseModel):
    approve: bool


class BatchIn(BaseModel):
    ids: list[int]
    approve: bool


class BatchItemOut(BaseModel):
    id: int
    ok: bool
    approval: Approval | None = None
    error: str | None = None


class RunIn(BaseModel):
    dry_run: bool


class ChatIn(BaseModel):
    message: str


class DraftIn(BaseModel):
    body: str


class DraftOut(BaseModel):
    draft_id: str


def _mail_out(mail: MailItem, decision: Decision | None) -> MailOut:
    return MailOut(**mail.model_dump(exclude={"body"}), decision=decision)


def create_app(deps: Deps) -> FastAPI:
    app = FastAPI(title="Pigeon")
    # Local only: reject other Host headers (blocks DNS-rebinding pages from reaching the API).
    app.add_middleware(
        TrustedHostMiddleware, allowed_hosts=["127.0.0.1", "localhost", "testserver"]
    )
    store = deps.store
    run_lock = threading.Lock()

    def need_mail(mail_id: str) -> MailItem:
        mail = store.get_mail(mail_id)
        if mail is None:
            raise HTTPException(404, f"mail {mail_id} not found")
        return mail

    def resolve(approval_id: int, approve: bool) -> Approval:
        """Resolve one approval. Raises KeyError (unknown) or ValueError (not pending)."""
        approval = store.get_approval(approval_id)
        if approval is None:
            raise KeyError(f"approval {approval_id} not found")
        if approval.status != "pending":
            raise ValueError(f"approval {approval_id} is already {approval.status}")
        # A rejection touches no Gmail state, so it must work without Gmail credentials.
        actions = deps.actions() if approve else None
        return resolve_approval(store, actions, approval_id, approve)

    @app.get("/digest/today", response_model=DigestOut)
    def digest_today():
        run = store.latest_finished_run()
        if run is None:
            raise HTTPException(404, "no run yet")
        since = deps.now() - timedelta(hours=max(deps.settings.lookback_hours, 24))
        flagged = [_mail_out(m, d) for m, d in store.list_mails(flagged=True, since=since)]
        return DigestOut(
            run_id=run.id, finished_at=run.finished_at, digest=run.digest, flagged=flagged
        )

    @app.get("/mails", response_model=list[MailOut])
    def list_mails(flagged: bool | None = None, category: Category | None = None):
        return [_mail_out(m, d) for m, d in store.list_mails(flagged=flagged, category=category)]

    @app.get("/mails/{mail_id}", response_model=MailDetailOut)
    def get_mail(mail_id: str):
        mail = need_mail(mail_id)
        return MailDetailOut(**mail.model_dump(), decision=store.get_decision(mail_id))

    @app.get("/approvals", response_model=list[Approval])
    def list_approvals():
        return store.list_approvals()

    # Declared before /approvals/{id} so "batch" is not parsed as an id.
    @app.post("/approvals/batch", response_model=list[BatchItemOut])
    def batch_approvals(body: BatchIn):
        results: list[BatchItemOut] = []
        for approval_id in body.ids:
            try:
                approval = resolve(approval_id, body.approve)
                results.append(BatchItemOut(id=approval_id, ok=True, approval=approval))
            except KeyError:
                results.append(BatchItemOut(id=approval_id, ok=False, error="not found"))
            except ValueError:
                results.append(BatchItemOut(id=approval_id, ok=False, error="not pending"))
            except HTTPException as e:
                results.append(BatchItemOut(id=approval_id, ok=False, error=str(e.detail)))
            except Exception as e:
                log.exception("approval %s failed", approval_id)
                results.append(BatchItemOut(id=approval_id, ok=False, error=str(e)))
        return results

    @app.post("/approvals/{approval_id}", response_model=Approval)
    def post_approval(approval_id: int, body: ApprovalIn):
        try:
            return resolve(approval_id, body.approve)
        except KeyError as e:
            raise HTTPException(404, str(e.args[0])) from e
        except ValueError as e:
            raise HTTPException(409, str(e.args[0])) from e

    @app.get("/actions", response_model=list[ActionRecord])
    def list_actions(limit: int = Query(100, ge=1, le=1000)):
        return store.list_actions(limit)

    @app.post("/runs", response_model=RunSummary)
    async def post_runs(body: RunIn):
        dry_run = body.dry_run

        def work() -> RunSummary:
            # The worker thread acquires and releases the lock itself, so it is held exactly
            # as long as the thread runs, even if the request is cancelled while waiting.
            if not run_lock.acquire(blocking=False):
                raise HTTPException(409, "run already in progress")
            try:
                if store.has_running_run():  # e.g. a cron `pigeon run` in another process
                    raise HTTPException(409, "run already in progress")
                swarm = deps.swarm()  # fail fast (503) before fetching anything
                actions = None if dry_run else deps.actions()
                mails = deps.fetch_mails()
                return run_pipeline(
                    settings=deps.settings,
                    mails=mails,
                    swarm=swarm,
                    store=store,
                    actions=actions,
                    dry_run=dry_run,
                )
            except RunInProgress as e:
                raise HTTPException(409, str(e)) from e
            finally:
                run_lock.release()

        return await run_in_threadpool(work)

    @app.post("/mails/{mail_id}/chat")
    def chat(mail_id: str, body: ChatIn):
        mail = need_mail(mail_id)
        reply = deps.reply()
        chunks = reply.chat(mail, store.get_decision(mail_id), body.message)
        return StreamingResponse(chunks, media_type="text/plain; charset=utf-8")

    @app.post("/mails/{mail_id}/draft", response_model=DraftOut)
    def draft(mail_id: str, body: DraftIn):
        mail = need_mail(mail_id)
        try:
            draft_id = save_draft(deps.actions(), mail, body.body)
        except HTTPException:
            raise
        except Exception as e:
            log.exception("draft failed")
            raise HTTPException(502, f"Gmail draft failed: {e}") from e
        if draft_id is None:
            raise HTTPException(502, "Gmail draft failed")
        return DraftOut(draft_id=draft_id)

    return app


def build_deps(settings: Settings) -> Deps:
    """Real dependencies, each built on first use and then cached."""
    store = Store(settings.db_path)
    lock = threading.RLock()
    gmail_lock = threading.RLock()  # one Gmail service is shared by all request threads
    cache: dict[str, Any] = {}

    def once(key: str, make: Callable[[], Any]) -> Any:
        with lock:
            if key not in cache:
                cache[key] = make()
            return cache[key]

    def gmail() -> tuple[Any, Settings]:
        def make():
            from pigeon.gmail.auth import AuthRequired, get_service

            # get_service is non-interactive: it never starts the OAuth flow from a request.
            try:
                service = get_service(settings)
            except AuthRequired as e:
                raise HTTPException(503, str(e)) from e
            resolved = settings
            if not settings.user_email:
                with gmail_lock:
                    profile = service.users().getProfile(userId="me").execute()
                resolved = Settings(**{**settings.__dict__, "user_email": profile["emailAddress"]})
            return service, resolved

        return once("gmail", make)

    def ids():
        from pigeon.agents.provision import PigeonIds

        loaded = PigeonIds.load(settings.ids_path)
        if loaded is None:
            raise HTTPException(503, "run `pigeon provision` first")
        return loaded

    def actions():
        def make():
            import httpx

            from pigeon.gmail.actions import GmailActions

            return GmailActions(gmail()[0], store, httpx.Client(), lock=gmail_lock)

        return once("actions", make)

    def swarm():
        def make():
            import anthropic

            from pigeon.swarm.run import SwarmRunner

            return SwarmRunner(anthropic.Anthropic(), ids(), settings.session_budget_cents)

        return once("swarm", make)

    def reply():
        def make():
            import anthropic

            from pigeon.reply import ReplyAssistant

            return ReplyAssistant(
                anthropic.Anthropic(), ids(), store, settings.session_budget_cents
            )

        return once("reply", make)

    def fetch_mails() -> list[MailItem]:
        from pigeon.gmail.fetch import GmailFetcher

        service, resolved = gmail()
        fetcher = GmailFetcher(
            service, store, resolved.user_email, resolved.body_limit, lock=gmail_lock
        )
        return fetch_for_run(fetcher, store, resolved)

    return Deps(
        store=store,
        settings=settings,
        actions=actions,
        swarm=swarm,
        reply=reply,
        fetch_mails=fetch_mails,
    )
