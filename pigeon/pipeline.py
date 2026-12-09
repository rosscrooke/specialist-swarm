"""One daily run: fetch -> swarm -> policy gate -> Gmail actions / approvals -> store."""

from __future__ import annotations

import logging
import math
from dataclasses import dataclass
from datetime import UTC, datetime

from pigeon.config import Settings
from pigeon.gmail.actions import GmailActions
from pigeon.gmail.fetch import GmailFetcher
from pigeon.policy import UnsubAction, evaluate_unsubscribe
from pigeon.store import Approval, Store
from pigeon.swarm.run import BatchRunner
from pigeon.swarm.schema import Decision, MailItem

log = logging.getLogger(__name__)

BACKFILL_HOURS = 24 * 30
INCREMENTAL_MAX = 500
NO_NEW_MAIL = "No new mail since the last run."


class RunInProgress(RuntimeError):
    """Another run (possibly in another process) is still running."""

    def __init__(self) -> None:
        super().__init__("run already in progress")


@dataclass
class RunSummary:
    run_id: str
    processed: int = 0
    flagged: int = 0
    auto_unsubscribed: int = 0
    approvals_added: int = 0
    undecided: int = 0
    digest: str = ""


def fetch_for_run(
    fetcher: GmailFetcher, store: Store, settings: Settings, now: datetime | None = None
) -> list[MailItem]:
    """Until a live run has finished ok, backfill a month; afterwards look back
    `lookback_hours`, or further to cover the gap since the last ok live run (max a month)."""
    if not store.has_live_run():
        return fetcher.fetch_recent(
            lookback_hours=BACKFILL_HOURS, max_results=settings.backfill_max
        )
    hours = settings.lookback_hours
    last = store.last_ok_live_run_started_at()
    if last is not None:
        gap = ((now or datetime.now(UTC)) - last).total_seconds() / 3600
        hours = min(max(hours, math.ceil(gap)), BACKFILL_HOURS)
    return fetcher.fetch_recent(lookback_hours=hours, max_results=INCREMENTAL_MAX)


def run_pipeline(
    *,
    settings: Settings,
    mails: list[MailItem],
    swarm: BatchRunner,
    store: Store,
    actions: GmailActions | None,
    dry_run: bool,
) -> RunSummary:
    if store.has_running_run():
        raise RunInProgress()
    for m in mails:
        store.upsert_mail(m)
    todo = [m for m in mails if not store.is_decided(m.id)]
    # Mails left undecided by earlier runs are retried too.
    seen = {m.id for m in todo}
    todo += [m for m in store.list_undecided_mails(settings.backfill_max) if m.id not in seen]
    run_id = store.start_run(dry_run)
    try:
        return _execute_run(run_id, todo, settings, swarm, store, actions, dry_run)
    except BaseException as e:
        store.finish_run(run_id, "failed", f"Run failed: {type(e).__name__}: {e}"[:500])
        raise


def _execute_run(
    run_id: str,
    todo: list[MailItem],
    settings: Settings,
    swarm: BatchRunner,
    store: Store,
    actions: GmailActions | None,
    dry_run: bool,
) -> RunSummary:
    summary = RunSummary(run_id=run_id)
    live = actions is not None and not dry_run
    if live:
        actions.ensure_labels()

    digests: list[str] = []
    all_ran = True
    size = settings.batch_size
    for start in range(0, len(todo), size):
        batch = todo[start : start + size]
        try:
            parsed = swarm.run_batch(batch)
        except Exception:
            log.exception("swarm batch failed")
            all_ran = False
            for m in batch:
                store.mark_undecided(run_id, m.id)
            summary.undecided += len(batch)
            continue
        by_id = {m.id: m for m in batch}
        for mail_id in parsed.undecided:
            store.mark_undecided(run_id, mail_id)
        summary.undecided += len(parsed.undecided)
        if parsed.digest:
            digests.append(parsed.digest)
        for d in parsed.decisions:
            store.save_decision(run_id, d)
            summary.processed += 1
            _apply(
                by_id[d.mail_id], d, settings, store, actions if live else None, summary, dry_run
            )
            if live:
                store.mark_applied(d.mail_id)

    if live:  # decisions kept from earlier dry runs are applied without calling the swarm
        for mail, d in store.list_unapplied_decisions():
            _apply(mail, d, settings, store, actions, summary, dry_run=False)
            store.mark_applied(mail.id)

    summary.digest = "\n\n".join(digests) if todo else NO_NEW_MAIL
    status = "ok" if all_ran and summary.undecided == 0 else "partial"
    store.finish_run(run_id, status, summary.digest)
    return summary


def _apply(
    mail: MailItem,
    d: Decision,
    settings: Settings,
    store: Store,
    actions: GmailActions | None,
    summary: RunSummary,
    dry_run: bool,
) -> None:
    """Apply one decision. `actions` is None when nothing may touch Gmail."""

    def plan(action: str) -> None:
        if dry_run:
            store.log_action(mail.id, action, "skipped", f"dry-run: {action}")

    if d.flag_today:
        summary.flagged += 1
    if actions:
        actions.label_category(mail.id, d.category)
        if d.flag_today:
            actions.flag_important(mail.id)
    else:
        plan("label_category")
        if d.flag_today:
            plan("flag_important")

    action, reasons = evaluate_unsubscribe(mail, d, settings.ad_threshold)
    if action == UnsubAction.AUTO:
        if store.was_unsubscribed(mail.from_addr):
            store.log_action(mail.id, "unsubscribe", "skipped", "sender already unsubscribed")
        elif actions:
            if actions.unsubscribe(mail):
                summary.auto_unsubscribed += 1
        else:
            plan("unsubscribe")
    elif action == UnsubAction.APPROVAL:
        summary.approvals_added += store.ensure_approval(mail.id, "unsubscribe", reasons)[1]

    if d.delete_candidate:
        reason = d.delete_reason or "flagged as delete candidate"
        summary.approvals_added += store.ensure_approval(mail.id, "delete", [reason])[1]


def resolve_approval(
    store: Store, actions: GmailActions, approval_id: int, approve: bool
) -> Approval:
    approval = store.get_approval(approval_id)
    if approval is None:
        raise KeyError(f"approval {approval_id} not found")
    # The claim is atomic, so two concurrent approvals can never both run the action.
    if not store.claim_approval(approval_id, "approved" if approve else "rejected"):
        raise ValueError(f"approval {approval_id} is not pending")
    if approve:
        ok = False
        try:
            mail = store.get_mail(approval.mail_id)
            if mail is None:
                ok = False
            elif approval.kind == "delete":
                ok = actions.trash(mail.id)
            else:
                ok = actions.unsubscribe(mail, allow_get=True)
        finally:  # never leave a claimed approval stuck in "approved"
            store.resolve_approval(approval_id, "done" if ok else "failed")
    return store.get_approval(approval_id)
