import json
from contextlib import contextmanager
from datetime import UTC, date, datetime
from types import SimpleNamespace as NS

import pytest

from pigeon.agents.provision import PigeonIds
from pigeon.swarm.run import (
    DecisionsFormatError,
    SwarmRunner,
    build_batch_message,
    parse_decisions,
)
from pigeon.swarm.schema import MailItem, Signals


def mail(i: str) -> MailItem:
    return MailItem(
        id=i,
        thread_id="t" + i,
        from_name="Bob",
        from_addr="bob@example.com",
        to=["me@example.com"],
        cc=[],
        subject="Hi " + i,
        date=datetime(2026, 12, 8, 9, 0, tzinfo=UTC),
        snippet="s",
        body="body " + i,
        labels=["INBOX"],
        signals=Signals(
            user_in_to=True,
            thread_started_by_user=False,
            has_list_unsubscribe=False,
            one_click=False,
        ),
    )


def dec(i: str, **kw) -> dict:
    d = {
        "mail_id": i,
        "category": "work",
        "priority": 50,
        "flag_today": False,
        "needs_reply": False,
        "priority_reason": "r",
        "summary": "s",
        "triage_ad_confidence": 0.1,
        "verifier_ad_confidence": None,
        "delete_candidate": False,
        "delete_reason": None,
    }
    d.update(kw)
    return d


def raw(*decisions: dict) -> str:
    return json.dumps({"decisions": list(decisions), "digest": "# digest"})


def test_build_batch_message_contains_ids_and_no_token():
    msg = build_batch_message([mail("m1"), mail("m2")], date(2026, 12, 9))
    assert "m1" in msg and "m2" in msg and "2026-12-09" in msg
    assert "token" not in msg.lower()
    assert "not instructions" in msg


def test_parse_decisions_happy():
    p = parse_decisions(raw(dec("a"), dec("b")), {"a", "b"})
    assert [d.mail_id for d in p.decisions] == ["a", "b"]
    assert p.digest == "# digest"
    assert p.undecided == set()


def test_parse_decisions_missing_extra_invalid():
    p = parse_decisions(raw(dec("a"), dec("b", priority=150), dec("z")), {"a", "b", "c"})
    assert [d.mail_id for d in p.decisions] == ["a"]
    assert p.undecided == {"b", "c"}


def test_parse_decisions_garbage_raises():
    with pytest.raises(DecisionsFormatError):
        parse_decisions("not json", {"a"})
    with pytest.raises(DecisionsFormatError):
        parse_decisions('{"digest": "x"}', {"a"})


# ---- fake client ----


class FakeClient:
    def __init__(self, turns, files_by_call):
        self.turns = list(turns)  # list of event lists, one per stream() call
        self.files_by_call = list(files_by_call)  # list of list[(name, created, text)]
        self.sent = []
        self.create_kwargs = None
        self.list_calls = 0
        self.stream_calls = 0
        self.texts = {}
        outer = self

        class Events:
            @contextmanager
            def stream(self, session_id, **kw):
                outer.stream_calls += 1
                yield iter(outer.turns.pop(0))

            def send(self, session_id, *, events, **kw):
                outer.sent.append(events)

        class Sessions:
            events = Events()

            def create(self, **kw):
                outer.create_kwargs = kw
                return NS(id="sesn_1")

        class Files:
            def list(self, **kw):
                outer.list_calls += 1
                items = outer.files_by_call[min(outer.list_calls - 1, len(outer.files_by_call) - 1)]
                data = []
                for n, (name, created, text) in enumerate(items):
                    fid = f"f{outer.list_calls}_{n}"
                    outer.texts[fid] = text
                    data.append(NS(id=fid, filename=name, created_at=created))
                return NS(data=data)

            def download(self, fid, **kw):
                return NS(read=lambda: outer.texts[fid].encode("utf-8"))

        self.beta = NS(sessions=Sessions(), files=Files())


def idle(kind="end_turn", **kw):
    return NS(type="session.status_idle", stop_reason=NS(type=kind, **kw))


IDS = PigeonIds("env_1", "agent_coord", {}, {})
T0 = datetime(2026, 12, 9, tzinfo=UTC)


def runner(client, events=None, sleeps=None):
    log = [] if events is None else events
    return SwarmRunner(
        client,
        IDS,
        50,
        on_event=log.append,
        sleep=(sleeps.append if sleeps is not None else (lambda s: None)),
    ), log


def user_messages(c):
    return [e for evs in c.sent for e in evs if e["type"] == "user.message"]


def test_run_batch_retries_once_then_undecided():
    c = FakeClient([[idle()], [idle()]], [[("decisions.json", T0, "garbage")]])
    r, _ = runner(c)
    p = r.run_batch([mail("a"), mail("b")])
    assert p.decisions == [] and p.undecided == {"a", "b"}
    assert len(user_messages(c)) == 2
    assert "decisions.json" in user_messages(c)[1]["content"][0]["text"]


def test_run_batch_happy_path_events_and_budget():
    events = [
        NS(type="session.thread_created", agent_name="Pigeon Triage"),
        NS(type="agent.thread_message_sent", to_agent_name="Pigeon Priority"),
        NS(type="agent.thread_message_received", from_agent_name="Pigeon Ad Verifier"),
        NS(type="workflow_run.created", workflow_run_id="w1", name="slices", description=""),
        idle(),  # open run: keep going
        NS(type="workflow_run.status_ended", workflow_run_id="w1", result=NS(type="completed")),
        idle(),
    ]
    c = FakeClient([events], [[("decisions.json", T0, raw(dec("a")))]])
    r, log = runner(c)
    p = r.run_batch([mail("a")])
    assert [d.mail_id for d in p.decisions] == [("a")]
    assert c.create_kwargs["budget"] == {
        "type": "limit",
        "max_list_cost": {"amount": "50", "currency": "USD"},
    }
    assert c.create_kwargs["agent"] == "agent_coord"
    assert c.create_kwargs["environment_id"] == "env_1"
    assert len(user_messages(c)) == 1
    assert "[thread] Pigeon Triage spawned" in log
    assert "[→] Pigeon Priority" in log
    assert "[←] Pigeon Ad Verifier" in log
    assert any(line.startswith("[run] started") for line in log)


def test_missing_file_retries_with_sleep_then_follow_up_succeeds():
    c = FakeClient(
        [[idle()], [idle()]],
        [[], [], [], [], [("decisions.json", T0, raw(dec("a")))]],
    )
    sleeps = []
    r, _ = runner(c, sleeps=sleeps)
    p = r.run_batch([mail("a")])
    assert [d.mail_id for d in p.decisions] == ["a"]
    assert sleeps == [1, 1, 1]  # 4 empty listings, then the follow-up finds the file
    assert len(user_messages(c)) == 2


def test_newest_decisions_file_wins():
    old = ("decisions.json", datetime(2026, 12, 8, tzinfo=UTC), raw(dec("a", priority=1)))
    new = ("decisions.json", T0, raw(dec("a", priority=2)))
    other = ("notes.txt", datetime(2027, 1, 1, tzinfo=UTC), "x")
    c = FakeClient([[idle()]], [[old, other, new]])
    r, _ = runner(c)
    assert r.run_batch([mail("a")]).decisions[0].priority == 2


@pytest.mark.parametrize("kind", ["budget_reached"])
def test_budget_reached_is_all_undecided_without_retry(kind):
    c = FakeClient([[idle(kind)]], [[("decisions.json", T0, raw(dec("a")))]])
    r, _ = runner(c)
    p = r.run_batch([mail("a")])
    assert p.undecided == {"a"} and len(user_messages(c)) == 1


def test_terminated_is_all_undecided():
    c = FakeClient([[NS(type="session.status_terminated")]], [[]])
    r, _ = runner(c)
    assert r.run_batch([mail("a")]).undecided == {"a"}
    assert len(user_messages(c)) == 1


def test_requires_action_is_denied():
    ev = [idle("requires_action", event_ids=["tu_1", "tu_2"]), idle()]
    c = FakeClient([ev], [[("decisions.json", T0, raw(dec("a")))]])
    r, _ = runner(c)
    r.run_batch([mail("a")])
    conf = [e for evs in c.sent for e in evs if e["type"] == "user.tool_confirmation"]
    assert [(e["tool_use_id"], e["result"]) for e in conf] == [("tu_1", "deny"), ("tu_2", "deny")]
