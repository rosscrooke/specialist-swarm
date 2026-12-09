import json
from pathlib import Path

import pytest

from pigeon.config import Settings
from pigeon.pipeline import fetch_for_run, resolve_approval, run_pipeline
from pigeon.store import Store
from pigeon.swarm.run import ParsedBatch
from pigeon.swarm.schema import Category, Decision, MailItem

FIXTURE = Path(__file__).parent / "fixtures" / "inbox.json"


def load_mails() -> list[MailItem]:
    return [MailItem.model_validate(x) for x in json.loads(FIXTURE.read_text())]


def dec(mail_id, category, priority=10, flag=False, ad=0.0, ver=None, delete=None):
    return Decision(
        mail_id=mail_id,
        category=category,
        priority=priority,
        flag_today=flag,
        needs_reply=flag,
        priority_reason="r",
        summary="s",
        triage_ad_confidence=ad,
        verifier_ad_confidence=ver,
        delete_candidate=delete is not None,
        delete_reason=delete,
    )


CANNED = {
    "m01": dec("m01", Category.work, 90, True),
    "m02": dec("m02", Category.work, 85, True),
    "m03": dec("m03", Category.personal, 60),
    "m04": dec("m04", Category.transactional),
    "m05": dec("m05", Category.transactional),
    "m06": dec("m06", Category.notification, delete="stale build notification"),
    "m07": dec("m07", Category.notification),
    "m08": dec("m08", Category.newsletter, ad=0.1),
    "m09": dec("m09", Category.ad, ad=0.97, ver=0.95),
    "m10": dec("m10", Category.ad, ad=0.97, ver=0.95),
    "m11": dec("m11", Category.ad, ad=0.97, ver=0.95),
    "m12": dec("m12", Category.ad, ad=0.97, ver=0.95),
}


class FakeSwarm:
    def __init__(self, skip=(), fail_on_call=None):
        self.skip = set(skip)
        self.calls = []
        self.fail_on_call = fail_on_call

    def run_batch(self, mails):
        self.calls.append([m.id for m in mails])
        if self.fail_on_call == len(self.calls):
            raise RuntimeError("boom")
        ds = [CANNED[m.id] for m in mails if m.id not in self.skip]
        return ParsedBatch(
            decisions=ds,
            digest=f"digest{len(self.calls)}",
            undecided={m.id for m in mails} & self.skip,
        )


class FakeActions:
    def __init__(self, store, trash_ok=True):
        self.store = store
        self.trash_ok = trash_ok
        self.calls = []

    def ensure_labels(self):
        self.calls.append(("ensure_labels",))

    def label_category(self, mail_id, category):
        self.calls.append(("label", mail_id))
        return True

    def flag_important(self, mail_id):
        self.calls.append(("flag", mail_id))
        return True

    def unsubscribe(self, mail, allow_get=False):
        self.calls.append(("unsub", mail.id, allow_get))
        self.store.mark_unsubscribed(mail.from_addr)
        return True

    def trash(self, mail_id):
        self.calls.append(("trash", mail_id))
        return self.trash_ok


@pytest.fixture
def store(tmp_path):
    return Store(tmp_path / "p.db")


def kinds(store):
    return sorted((a.mail_id, a.kind) for a in store.list_approvals())


def test_dry_run_takes_no_actions_but_records_approvals(store):
    actions = FakeActions(store)
    s = run_pipeline(
        settings=Settings(),
        mails=load_mails(),
        swarm=FakeSwarm(),
        store=store,
        actions=actions,
        dry_run=True,
    )
    assert actions.calls == []
    assert s.processed == 12 and s.flagged == 2 and s.auto_unsubscribed == 0
    assert s.digest == "digest1"
    assert kinds(store) == [
        ("m06", "delete"),
        ("m11", "unsubscribe"),
        ("m12", "unsubscribe"),
    ]
    planned = [a for a in store.list_actions() if a.detail == "dry-run: unsubscribe"]
    assert {a.mail_id for a in planned} == {"m09", "m10"}
    assert store.latest_run().status == "ok"


def test_live_run_flags_and_auto_unsubscribes_only_gated(store):
    actions = FakeActions(store)
    s = run_pipeline(
        settings=Settings(),
        mails=load_mails(),
        swarm=FakeSwarm(),
        store=store,
        actions=actions,
        dry_run=False,
    )
    assert actions.calls[0] == ("ensure_labels",)
    assert sorted(c[1] for c in actions.calls if c[0] == "unsub") == ["m09", "m10"]
    assert sorted(c[1] for c in actions.calls if c[0] == "flag") == ["m01", "m02"]
    assert sum(c[0] == "label" for c in actions.calls) == 12
    assert s.auto_unsubscribed == 2 and s.approvals_added == 3
    assert kinds(store) == [("m06", "delete"), ("m11", "unsubscribe"), ("m12", "unsubscribe")]
    reasons = {a.mail_id: a.reasons for a in store.list_approvals()}
    assert "user has written to this sender" in reasons["m12"]
    assert reasons["m06"] == ["stale build notification"]


def test_rerun_is_idempotent(store):
    actions = FakeActions(store)
    kw = {
        "settings": Settings(),
        "mails": load_mails(),
        "swarm": FakeSwarm(),
        "store": store,
        "actions": actions,
        "dry_run": False,
    }
    run_pipeline(**kw)
    before = len(actions.calls)
    s = run_pipeline(**kw)
    assert s.processed == 0
    assert [c for c in actions.calls[before:] if c[0] != "ensure_labels"] == []


def test_auto_with_already_unsubscribed_sender_is_skipped(store):
    store.mark_unsubscribed("promo@dealzone.example.com")
    actions = FakeActions(store)
    run_pipeline(
        settings=Settings(),
        mails=load_mails(),
        swarm=FakeSwarm(),
        store=store,
        actions=actions,
        dry_run=False,
    )
    assert [c[1] for c in actions.calls if c[0] == "unsub"] == ["m10"]
    assert any(a.mail_id == "m09" and a.status == "skipped" for a in store.list_actions())


def test_undecided_mails_get_no_actions(store):
    actions = FakeActions(store)
    s = run_pipeline(
        settings=Settings(),
        mails=load_mails(),
        swarm=FakeSwarm(skip={"m01", "m09"}),
        store=store,
        actions=actions,
        dry_run=False,
    )
    assert s.undecided == 2 and s.processed == 10
    assert not [c for c in actions.calls if len(c) > 1 and c[1] in {"m01", "m09"}]
    assert not store.is_decided("m01")


def test_failed_batch_is_marked_undecided_and_run_is_partial(store):
    swarm = FakeSwarm(fail_on_call=1)
    s = run_pipeline(
        settings=Settings(batch_size=6),
        mails=load_mails(),
        swarm=swarm,
        store=store,
        actions=None,
        dry_run=True,
    )
    assert len(swarm.calls) == 2
    assert s.undecided == 6 and s.processed == 6
    assert store.latest_run().status == "partial"
    assert store.get_mail("m01") is not None and not store.is_decided("m01")


def _pending(store, mail_id, kind):
    return store.add_approval(mail_id, kind, ["why"])


def test_approve_delete_trashes_and_marks_done(store):
    for m in load_mails():
        store.upsert_mail(m)
    actions = FakeActions(store)
    aid = _pending(store, "m06", "delete")
    a = resolve_approval(store, actions, aid, True)
    assert a.status == "done" and ("trash", "m06") in actions.calls
    with pytest.raises(ValueError):
        resolve_approval(store, actions, aid, True)


def test_approve_unsubscribe_allows_get(store):
    for m in load_mails():
        store.upsert_mail(m)
    actions = FakeActions(store)
    a = resolve_approval(store, actions, _pending(store, "m11", "unsubscribe"), True)
    assert a.status == "done" and ("unsub", "m11", True) in actions.calls


def test_approval_on_missing_mail_marks_failed(store):
    actions = FakeActions(store, trash_ok=False)
    for m in load_mails():
        store.upsert_mail(m)
    assert (
        resolve_approval(store, actions, _pending(store, "m06", "delete"), True).status == "failed"
    )
    aid = _pending(store, "ghost", "delete")
    assert resolve_approval(store, actions, aid, True).status == "failed"


def test_reject_marks_rejected(store):
    actions = FakeActions(store)
    aid = _pending(store, "m06", "delete")
    assert resolve_approval(store, actions, aid, False).status == "rejected"
    assert actions.calls == []


class FakeFetcher:
    def __init__(self):
        self.calls = []

    def fetch_recent(self, lookback_hours, max_results):
        self.calls.append((lookback_hours, max_results))
        return []


def test_fetch_for_run_backfills_on_empty_store(store):
    f = FakeFetcher()
    fetch_for_run(f, store, Settings(backfill_max=77))
    assert f.calls == [(720, 77)]


def test_fetch_for_run_is_incremental_once_live_run_finished(store):
    store.finish_run(store.start_run(dry_run=False), "ok", "")
    f = FakeFetcher()
    fetch_for_run(f, store, Settings(lookback_hours=12))
    assert f.calls == [(12, 500)]


def test_fetch_for_run_backfills_until_first_live_run(store):
    store.upsert_mail(load_mails()[0])
    store.finish_run(store.start_run(dry_run=True), "ok", "")
    f = FakeFetcher()
    fetch_for_run(f, store, Settings(backfill_max=50, lookback_hours=12))
    assert f.calls == [(720, 50)]


def _dry_then_live(store):
    swarm, actions = FakeSwarm(), FakeActions(store)
    kw = {"settings": Settings(), "mails": load_mails(), "swarm": swarm, "store": store}
    run_pipeline(**kw, actions=actions, dry_run=True)
    live = run_pipeline(**kw, actions=actions, dry_run=False)
    return swarm, actions, live


def test_dry_run_then_live_applies_actions(store):
    swarm, actions, live = _dry_then_live(store)
    assert len(swarm.calls) == 1
    assert sorted(c[1] for c in actions.calls if c[0] == "flag") == ["m01", "m02"]
    assert sorted(c[1] for c in actions.calls if c[0] == "unsub") == ["m09", "m10"]
    assert live.auto_unsubscribed == 2
    assert kinds(store) == [("m06", "delete"), ("m11", "unsubscribe"), ("m12", "unsubscribe")]
    assert store.list_unapplied_decisions() == []


def test_live_run_does_not_reapply(store):
    _, actions, _ = _dry_then_live(store)
    before = len(actions.calls)
    run_pipeline(
        settings=Settings(),
        mails=load_mails(),
        swarm=FakeSwarm(),
        store=store,
        actions=actions,
        dry_run=False,
    )
    assert [c for c in actions.calls[before:] if c[0] != "ensure_labels"] == []


def test_resolved_approval_not_recreated_by_live_run(store):
    actions = FakeActions(store)
    kw = {"settings": Settings(), "mails": load_mails(), "swarm": FakeSwarm(), "store": store}
    run_pipeline(**kw, actions=actions, dry_run=True)
    for a in store.list_approvals():
        resolve_approval(store, actions, a.id, False)
    live = run_pipeline(**kw, actions=actions, dry_run=False)
    assert store.list_approvals() == []
    assert live.approvals_added == 0


def test_digest_not_blank_after_rerun(store):
    kw = {"settings": Settings(), "mails": load_mails(), "swarm": FakeSwarm(), "store": store}
    run_pipeline(**kw, actions=None, dry_run=True)
    s = run_pipeline(**kw, actions=None, dry_run=True)
    assert s.digest == "No new mail since the last run."
    assert store.latest_run().digest == "No new mail since the last run."


def test_all_undecided_batch_marks_partial(store):
    ids = {m.id for m in load_mails()}
    s = run_pipeline(
        settings=Settings(),
        mails=load_mails(),
        swarm=FakeSwarm(skip=ids),
        store=store,
        actions=None,
        dry_run=True,
    )
    assert s.undecided == 12
    assert store.latest_run().status == "partial"


def test_partial_live_run_keeps_backfill(store):
    run_pipeline(
        settings=Settings(),
        mails=load_mails(),
        swarm=FakeSwarm(skip={"m01"}),
        store=store,
        actions=FakeActions(store),
        dry_run=False,
    )
    assert store.latest_run().status == "partial"
    f = FakeFetcher()
    fetch_for_run(f, store, Settings(backfill_max=50))
    assert f.calls == [(720, 50)]


def test_undecided_mails_retried_next_run(store):
    kw = {"settings": Settings(), "store": store, "actions": None, "dry_run": True}
    run_pipeline(**kw, mails=load_mails(), swarm=FakeSwarm(skip={"m01", "m03"}))
    swarm = FakeSwarm()
    s = run_pipeline(**kw, mails=[], swarm=swarm)
    assert swarm.calls == [["m03", "m01"]]  # newest first, oldest last
    assert s.processed == 2 and store.is_decided("m01")


def test_crash_marks_run_failed(store):
    class Boom(FakeActions):
        def ensure_labels(self):
            raise RuntimeError("labels exploded")

    with pytest.raises(RuntimeError):
        run_pipeline(
            settings=Settings(),
            mails=load_mails(),
            swarm=FakeSwarm(),
            store=store,
            actions=Boom(store),
            dry_run=False,
        )
    run = store.latest_run()
    assert run.status == "failed" and run.finished_at is not None
    assert "labels exploded" in run.digest


def test_double_approve_runs_action_once(store):
    import threading
    import time

    for m in load_mails():
        store.upsert_mail(m)

    class Slow(FakeActions):
        def trash(self, mail_id):
            time.sleep(0.05)
            return super().trash(mail_id)

    actions = Slow(store)
    aid = _pending(store, "m06", "delete")
    results = []

    def approve():
        try:
            results.append(resolve_approval(store, actions, aid, True).status)
        except ValueError:
            results.append("not pending")

    threads = [threading.Thread(target=approve) for _ in range(2)]
    for t in threads:
        t.start()
    for t in threads:
        t.join()
    assert [c for c in actions.calls if c[0] == "trash"] == [("trash", "m06")]
    assert sorted(results) == ["done", "not pending"]


def test_approve_action_exception_marks_failed(store):
    for m in load_mails():
        store.upsert_mail(m)

    class Broken(FakeActions):
        def trash(self, mail_id):
            raise RuntimeError("no gmail")

    aid = _pending(store, "m06", "delete")
    with pytest.raises(RuntimeError):
        resolve_approval(store, Broken(store), aid, True)
    assert store.get_approval(aid).status == "failed"


def test_refuses_when_run_in_progress(store):
    from pigeon.pipeline import RunInProgress

    store.start_run(dry_run=False)  # e.g. a cron run in another process
    swarm = FakeSwarm()
    with pytest.raises(RunInProgress):
        run_pipeline(
            settings=Settings(),
            mails=load_mails(),
            swarm=swarm,
            store=store,
            actions=None,
            dry_run=True,
        )
    assert swarm.calls == []
    assert store.has_running_run()


def test_stale_running_run_is_ignored(store):
    from datetime import UTC, datetime, timedelta

    run = store.start_run(dry_run=False)
    old = (datetime.now(UTC) - timedelta(hours=3)).isoformat()
    store.db.execute("UPDATE runs SET started_at=? WHERE id=?", (old, run))
    assert not store.has_running_run()


def test_cli_run_refuses_when_run_in_progress(tmp_path, monkeypatch):
    from pigeon.cli import main

    db = tmp_path / "cli.db"
    Store(db).start_run(dry_run=False)
    monkeypatch.setenv("PIGEON_DB_PATH", str(db))
    monkeypatch.setattr(
        "pigeon.cli._service_and_settings", lambda s: pytest.fail("must not touch Gmail")
    )
    with pytest.raises(SystemExit) as exc:
        main(["run"])
    assert "run already in progress" in str(exc.value.code)


def test_fetch_window_covers_gap_since_last_run(store):
    from datetime import UTC, datetime, timedelta

    t0 = datetime(2026, 12, 1, 7, tzinfo=UTC)
    run = store.start_run(dry_run=False)
    store.finish_run(run, "ok", "")
    store.db.execute("UPDATE runs SET started_at=? WHERE id=?", (t0.isoformat(), run))
    assert store.last_ok_live_run_started_at() == t0
    f = FakeFetcher()
    fetch_for_run(f, store, Settings(lookback_hours=24), now=t0 + timedelta(hours=50))
    fetch_for_run(f, store, Settings(lookback_hours=24), now=t0 + timedelta(hours=3))
    fetch_for_run(f, store, Settings(lookback_hours=24), now=t0 + timedelta(days=90))
    assert f.calls == [(50, 500), (24, 500), (720, 500)]
