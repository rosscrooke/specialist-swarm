from datetime import UTC, datetime

import pytest
from fastapi import HTTPException
from fastapi.testclient import TestClient

from pigeon.api import Deps, create_app
from pigeon.config import Settings
from pigeon.pipeline import RunSummary
from pigeon.store import Store
from pigeon.swarm.schema import Decision, MailItem, Signals

NOW = datetime(2026, 12, 8, 18, tzinfo=UTC)


def make_mail(id, hour=12, **kw):
    base = dict(  # noqa: C408
        id=id, thread_id="t-" + id, from_name="Ann", from_addr="ann@example.com",
        to=["me@example.com"], cc=[], subject=f"Subject {id}",
        date=datetime(2026, 12, 8, hour, tzinfo=UTC), snippet="snip", body=f"body of {id}",
        labels=["INBOX"],
        signals=Signals(
            user_in_to=True, thread_started_by_user=False,
            has_list_unsubscribe=False, one_click=False,
        ),
    )  # fmt: skip
    base.update(kw)
    return MailItem(**base)


def make_decision(mail_id, category="work", priority=50, flag=False):
    return Decision(
        mail_id=mail_id, category=category, priority=priority, flag_today=flag,
        needs_reply=flag, priority_reason="why", summary="sum", triage_ad_confidence=0.0,
        delete_candidate=False,
    )  # fmt: skip


class FakeActions:
    def __init__(self, draft_id="d1", trash_ok=True):
        self.draft_id = draft_id
        self.trash_ok = trash_ok
        self.trashed = []

    def trash(self, mail_id):
        self.trashed.append(mail_id)
        return self.trash_ok

    def unsubscribe(self, mail, allow_get=False):
        return True

    def create_draft(self, mail, body):
        return self.draft_id


class FakeReply:
    def chat(self, mail, decision, message):
        yield "Hello "
        yield f"re {mail.id}: {message}"


class FakeSwarm:
    pass


@pytest.fixture
def store(tmp_path):
    return Store(tmp_path / "api.db")


@pytest.fixture
def actions():
    return FakeActions()


@pytest.fixture
def client(store, actions):
    deps = Deps(
        store=store,
        settings=Settings(),
        actions=lambda: actions,
        swarm=lambda: FakeSwarm(),
        reply=lambda: FakeReply(),
        fetch_mails=list,
        now=lambda: NOW,
    )
    return TestClient(create_app(deps))


def seed(store):
    store.upsert_mail(make_mail("m1", 9))
    store.upsert_mail(make_mail("m2", 10))
    store.upsert_mail(make_mail("m3", 11))
    store.upsert_mail(make_mail("m4", 12))  # undecided
    run = store.start_run(False)
    store.save_decision(run, make_decision("m1", "work", 40, True))
    store.save_decision(run, make_decision("m2", "personal", 90, True))
    store.save_decision(run, make_decision("m3", "newsletter", 10, False))
    store.finish_run(run, "done", "# Digest")
    return run


def test_digest_404_when_no_run(client):
    assert client.get("/digest/today").status_code == 404


def test_digest_returns_flagged_sorted(client, store):
    run = seed(store)
    r = client.get("/digest/today")
    assert r.status_code == 200
    body = r.json()
    assert body["run_id"] == run
    assert body["digest"] == "# Digest"
    assert body["finished_at"] is not None
    assert [m["id"] for m in body["flagged"]] == ["m2", "m1"]
    assert "body" not in body["flagged"][0]
    assert body["flagged"][0]["decision"]["category"] == "personal"


def test_digest_skips_running_run(client, store):
    run = seed(store)
    store.start_run(False)  # a newer run still in progress
    body = client.get("/digest/today").json()
    assert body["run_id"] == run and body["digest"] == "# Digest"


def test_digest_flagged_limited_to_window(client, store):
    seed(store)
    store.upsert_mail(make_mail("old", date=datetime(2026, 12, 6, 9, tzinfo=UTC)))
    run = store.start_run(False)
    store.save_decision(run, make_decision("old", "work", 99, True))
    store.finish_run(run, "ok", "d")
    assert [m["id"] for m in client.get("/digest/today").json()["flagged"]] == ["m2", "m1"]


def test_mails_filter_flagged(client, store):
    seed(store)
    assert {m["id"] for m in client.get("/mails").json()} == {"m1", "m2", "m3", "m4"}
    assert [m["id"] for m in client.get("/mails?flagged=true").json()] == ["m2", "m1"]
    assert [m["id"] for m in client.get("/mails?category=newsletter").json()] == ["m3"]
    undecided = next(m for m in client.get("/mails").json() if m["id"] == "m4")
    assert undecided["decision"] is None
    assert undecided["date"].endswith(("Z", "+00:00"))


def test_mails_unknown_category_422(client):
    assert client.get("/mails?category=bogus").status_code == 422


def test_mail_404(client):
    assert client.get("/mails/nope").status_code == 404


def test_mail_detail_has_body_and_decision(client, store):
    seed(store)
    j = client.get("/mails/m2").json()
    assert j["body"] == "body of m2"
    assert j["decision"]["priority"] == 90
    assert client.get("/mails/m4").json()["decision"] is None


def test_approve_flow_and_409_on_second_approve(client, store, actions):
    seed(store)
    aid = store.add_approval("m3", "delete", ["stale"])
    assert [a["id"] for a in client.get("/approvals").json()] == [aid]
    r = client.post(f"/approvals/{aid}", json={"approve": True})
    assert r.status_code == 200
    assert r.json()["status"] == "done"
    assert actions.trashed == ["m3"]
    assert client.post(f"/approvals/{aid}", json={"approve": True}).status_code == 409
    assert client.post("/approvals/999", json={"approve": True}).status_code == 404
    assert client.get("/approvals").json() == []


def test_reject_does_not_need_gmail(store):
    def no_gmail():
        raise HTTPException(503, "no gmail")

    deps = Deps(
        store=store, settings=Settings(), actions=no_gmail, swarm=no_gmail, reply=no_gmail,
        fetch_mails=list,
    )  # fmt: skip
    c = TestClient(create_app(deps))
    seed(store)
    aid = store.add_approval("m3", "delete", ["stale"])
    r = c.post(f"/approvals/{aid}", json={"approve": False})
    assert r.status_code == 200
    assert r.json()["status"] == "rejected"


def test_batch_approvals_partial_failure(client, store, actions):
    seed(store)
    a1 = store.add_approval("m1", "delete", ["x"])
    a2 = store.add_approval("m2", "delete", ["y"])
    store.resolve_approval(a2, "rejected")
    a3 = store.add_approval("m3", "delete", ["z"])
    r = client.post("/approvals/batch", json={"ids": [a1, a2, 999, a3], "approve": True})
    assert r.status_code == 200
    out = r.json()
    assert [(o["id"], o["ok"], o["error"]) for o in out] == [
        (a1, True, None),
        (a2, False, "not pending"),
        (999, False, "not found"),
        (a3, True, None),
    ]
    assert out[0]["approval"]["status"] == "done"
    assert out[1]["approval"] is None
    assert actions.trashed == ["m1", "m3"]


def test_actions_limit(client, store):
    for i in range(5):
        store.log_action("m1", f"a{i}", "ok", "d")
    rows = client.get("/actions?limit=2").json()
    assert [r["action"] for r in rows] == ["a4", "a3"]
    assert set(rows[0]) == {"id", "mail_id", "action", "status", "detail", "at"}


def test_post_runs_dry_run(store, monkeypatch):
    seen = {}

    def fake_run_pipeline(**kw):
        seen.update(kw)
        return RunSummary(run_id="r1", processed=2, digest="d")

    monkeypatch.setattr("pigeon.api.run_pipeline", fake_run_pipeline)
    mails = [make_mail("m1")]
    swarm = FakeSwarm()
    deps = Deps(
        store=store, settings=Settings(), actions=lambda: pytest.fail("no gmail actions"),
        swarm=lambda: swarm, reply=lambda: FakeReply(), fetch_mails=lambda: mails,
    )  # fmt: skip
    c = TestClient(create_app(deps))
    r = c.post("/runs", json={"dry_run": True})
    assert r.status_code == 200
    assert r.json()["run_id"] == "r1"
    assert r.json()["processed"] == 2
    assert seen["dry_run"] is True
    assert seen["actions"] is None
    assert seen["swarm"] is swarm
    assert seen["mails"] == mails


def test_post_runs_live_uses_actions(client, actions, monkeypatch):
    seen = {}
    monkeypatch.setattr(
        "pigeon.api.run_pipeline",
        lambda **kw: seen.update(kw) or RunSummary(run_id="r2"),
    )
    assert client.post("/runs", json={"dry_run": False}).status_code == 200
    assert seen["actions"] is actions
    assert seen["dry_run"] is False


def test_post_runs_503_without_provisioning(store):
    def missing():
        raise HTTPException(503, "run `pigeon provision` first")

    deps = Deps(
        store=store, settings=Settings(), actions=lambda: FakeActions(), swarm=missing,
        reply=missing, fetch_mails=list,
    )  # fmt: skip
    r = TestClient(create_app(deps)).post("/runs", json={"dry_run": False})
    assert r.status_code == 503
    assert r.json()["detail"] == "run `pigeon provision` first"


def test_chat_streams_text(client, store):
    seed(store)
    r = client.post("/mails/m1/chat", json={"message": "hi"})
    assert r.status_code == 200
    assert r.headers["content-type"].startswith("text/plain")
    assert "utf-8" in r.headers["content-type"]
    assert r.text == "Hello re m1: hi"
    assert client.post("/mails/nope/chat", json={"message": "hi"}).status_code == 404


def test_draft_saved(client, store):
    seed(store)
    r = client.post("/mails/m1/draft", json={"body": "Thanks"})
    assert r.status_code == 200
    assert r.json() == {"draft_id": "d1"}
    assert client.post("/mails/nope/draft", json={"body": "x"}).status_code == 404


def test_draft_502_on_gmail_failure(client, store, actions):
    seed(store)
    actions.draft_id = None
    r = client.post("/mails/m1/draft", json={"body": "Thanks"})
    assert r.status_code == 502


def test_post_runs_requires_body(store):
    deps = Deps(
        store=store, settings=Settings(), actions=lambda: pytest.fail("called"),
        swarm=lambda: pytest.fail("swarm called"), reply=lambda: FakeReply(), fetch_mails=list,
    )  # fmt: skip
    c = TestClient(create_app(deps))
    assert c.post("/runs").status_code == 422
    assert c.post("/runs", json={}).status_code == 422


def test_post_runs_concurrent_returns_409(store, monkeypatch):
    import threading

    started, release = threading.Event(), threading.Event()

    def slow_pipeline(**kw):
        started.set()
        release.wait(5)
        return RunSummary(run_id="r1")

    monkeypatch.setattr("pigeon.api.run_pipeline", slow_pipeline)
    deps = Deps(
        store=store, settings=Settings(), actions=lambda: FakeActions(),
        swarm=lambda: FakeSwarm(), reply=lambda: FakeReply(), fetch_mails=list,
    )  # fmt: skip
    c = TestClient(create_app(deps))
    first = {}
    t = threading.Thread(target=lambda: first.update(r=c.post("/runs", json={"dry_run": True})))
    t.start()
    assert started.wait(5)
    r = c.post("/runs", json={"dry_run": True})
    assert r.status_code == 409
    assert r.json()["detail"] == "run already in progress"
    release.set()
    t.join(5)
    assert first["r"].status_code == 200
    assert c.post("/runs", json={"dry_run": True}).status_code == 200


def test_run_lock_released_by_worker(store):
    calls = []

    def swarm():
        calls.append(1)
        if len(calls) == 1:
            raise HTTPException(503, "run `pigeon provision` first")
        return FakeSwarm()

    deps = Deps(
        store=store, settings=Settings(), actions=lambda: FakeActions(), swarm=swarm,
        reply=lambda: FakeReply(), fetch_mails=list,
    )  # fmt: skip
    c = TestClient(create_app(deps))
    assert c.post("/runs", json={"dry_run": True}).status_code == 503
    # lock was released by the worker despite the exception: the next run is not a 409
    assert c.post("/runs", json={"dry_run": True}).status_code == 200


def test_post_runs_409_when_run_in_progress_elsewhere(store):
    store.start_run(False)  # a CLI/cron run in another process
    deps = Deps(
        store=store, settings=Settings(), actions=lambda: FakeActions(),
        swarm=lambda: FakeSwarm(), reply=lambda: FakeReply(),
        fetch_mails=lambda: pytest.fail("must not fetch"),
    )  # fmt: skip
    r = TestClient(create_app(deps)).post("/runs", json={"dry_run": True})
    assert r.status_code == 409
    assert r.json()["detail"] == "run already in progress"


def test_untrusted_host_rejected(client):
    assert client.get("/approvals", headers={"host": "evil.example.com"}).status_code == 400
    assert client.get("/approvals", headers={"host": "127.0.0.1:8000"}).status_code == 200
    assert client.get("/approvals", headers={"host": "localhost:8000"}).status_code == 200
