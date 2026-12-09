import base64
import email
import types
from urllib.parse import parse_qs

import httpx
import pytest
from googleapiclient.errors import HttpError

from pigeon.gmail.actions import GmailActions
from pigeon.store import Store
from pigeon.swarm.schema import Category, UnsubscribeInfo
from tests.test_store import make_mail


class _Req:
    def __init__(self, fn):
        self.fn = fn

    def execute(self):
        return self.fn()


class FakeGmail:
    """Records (name, kwargs) calls; `fail` maps a call name to an HttpError status."""

    def __init__(self, labels=None, fail=None):
        self.calls = []
        self.existing_labels = list(labels or [])
        self.fail = fail or {}

    def users(self):
        return self

    def _resource(self, ns):
        methods = ("list", "create", "modify", "send", "trash")
        return types.SimpleNamespace(
            **{m: (lambda m=m, **kw: self._dispatch(f"{ns}.{m}", kw)) for m in methods}
        )

    def labels(self):
        return self._resource("labels")

    def messages(self):
        return self._resource("messages")

    def drafts(self):
        return self._resource("drafts")

    def _call(self, name, kw, result=None):
        def run():
            self.calls.append((name, kw))
            if name in self.fail:
                raise HttpError(
                    resp=types.SimpleNamespace(status=self.fail[name], reason="Err"), content=b""
                )
            return result

        return _Req(run)

    def _dispatch(self, name, kw):
        result = None
        if name == "labels.list":
            result = {"labels": self.existing_labels}
        elif name == "labels.create":
            result = {"id": "id-" + kw["body"]["name"], "name": kw["body"]["name"]}
        elif name == "drafts.create":
            result = {"id": "draft1"}
        return self._call(name, kw, result)

    def named(self, name):
        return [kw for n, kw in self.calls if n == name]


@pytest.fixture
def store(tmp_path):
    return Store(tmp_path / "p.db")


def make_actions(store, svc, handler=None):
    http = httpx.Client(transport=httpx.MockTransport(handler or (lambda r: httpx.Response(200))))
    return GmailActions(svc, store, http)


def last_action(store):
    return store.list_actions(1)[0]


def test_ensure_labels_creates_only_missing_and_caches(store):
    svc = FakeGmail(labels=[{"id": "L1", "name": "Pigeon/Ad"}])
    a = make_actions(store, svc)
    labels = a.ensure_labels()
    created = [kw["body"]["name"] for kw in svc.named("labels.create")]
    assert "Pigeon/Ad" not in created
    assert {"Pigeon/Important", "Pigeon/Unsubscribed", "Pigeon/Newsletter"} <= set(created)
    assert labels["Pigeon/Ad"] == "L1"
    a.ensure_labels()
    assert len(svc.named("labels.list")) == 1


def test_flag_important_adds_label_and_star(store):
    svc = FakeGmail()
    a = make_actions(store, svc)
    assert a.flag_important("m1") is True
    kw = svc.named("messages.modify")[0]
    assert kw["id"] == "m1"
    assert kw["body"]["addLabelIds"] == ["id-Pigeon/Important", "STARRED"]
    assert last_action(store).action == "flag_important"
    assert last_action(store).status == "ok"


def test_label_category(store):
    svc = FakeGmail()
    a = make_actions(store, svc)
    assert a.label_category("m1", Category.ad) is True
    assert svc.named("messages.modify")[0]["body"]["addLabelIds"] == ["id-Pigeon/Ad"]


def test_unsubscribe_one_click_posts_and_archives(store):
    seen = []

    def handler(req):
        seen.append(req)
        return httpx.Response(204)

    svc = FakeGmail()
    a = make_actions(store, svc, handler)
    mail = make_mail()
    assert a.unsubscribe(mail) is True
    assert seen[0].method == "POST" and str(seen[0].url) == "https://x/u"
    assert parse_qs(seen[0].content.decode()) == {"List-Unsubscribe": ["One-Click"]}
    body = svc.named("messages.modify")[0]["body"]
    assert body["removeLabelIds"] == ["INBOX"]
    assert body["addLabelIds"] == ["id-Pigeon/Unsubscribed"]
    assert store.was_unsubscribed("ann@example.com")
    rec = store.list_actions()
    assert [(r.action, r.status) for r in reversed(rec)] == [
        ("unsubscribe", "ok"),
        ("archive", "ok"),
    ]
    assert rec[1].detail == "one-click"


def test_unsubscribe_mailto_sends_message(store):
    svc = FakeGmail()
    a = make_actions(store, svc)
    mail = make_mail(list_unsubscribe=UnsubscribeInfo(mailto="mailto:u@x.com?subject=Remove%20me"))
    assert a.unsubscribe(mail) is True
    sent = svc.named("messages.send")[0]["body"]
    msg = email.message_from_bytes(base64.urlsafe_b64decode(sent["raw"]))
    assert msg["To"] == "u@x.com" and msg["Subject"] == "unsubscribe"
    assert last_action(store).action == "archive"
    assert store.list_actions()[1].detail == "mailto"


def test_unsubscribe_mail_uses_fixed_subject(store):
    svc = FakeGmail()
    a = make_actions(store, svc)
    mailto = "mailto:u@x.com?subject=Buy%20now&body=hello%0D%0ABcc:evil@x.com"
    assert a.unsubscribe(make_mail(list_unsubscribe=UnsubscribeInfo(mailto=mailto))) is True
    sent = svc.named("messages.send")[0]["body"]
    msg = email.message_from_bytes(base64.urlsafe_b64decode(sent["raw"]))
    assert msg["To"] == "u@x.com" and msg["Subject"] == "unsubscribe"
    assert msg["Bcc"] is None
    assert msg.get_payload().strip() == ""


def test_unsubscribe_failure_does_not_archive(store):
    svc = FakeGmail()
    a = make_actions(store, svc, lambda r: httpx.Response(500))
    assert a.unsubscribe(make_mail()) is False
    assert svc.named("messages.modify") == []
    assert not store.was_unsubscribed("ann@example.com")
    rec = last_action(store)
    assert (rec.action, rec.status) == ("unsubscribe", "failed")
    assert "500" in rec.detail


def test_unsubscribe_network_error_logged(store):
    def handler(req):
        raise httpx.ConnectError("boom")

    svc = FakeGmail()
    a = make_actions(store, svc, handler)
    assert a.unsubscribe(make_mail()) is False
    assert last_action(store).status == "failed"
    assert svc.named("messages.modify") == []


def test_unsubscribe_ok_but_archive_fails(store):
    svc = FakeGmail(fail={"messages.modify": 500})
    a = make_actions(store, svc)
    assert a.unsubscribe(make_mail()) is True
    assert store.was_unsubscribed("ann@example.com")
    rec = last_action(store)
    assert (rec.action, rec.status) == ("archive", "failed")


def test_unsubscribe_get_only_requires_allow_get(store):
    seen = []

    def handler(req):
        seen.append(req)
        return httpx.Response(200)

    svc = FakeGmail()
    a = make_actions(store, svc, handler)
    mail = make_mail(list_unsubscribe=UnsubscribeInfo(https_url="https://x/u", one_click=False))
    assert a.unsubscribe(mail) is False
    assert seen == []
    rec = last_action(store)
    assert (rec.action, rec.status) == ("unsubscribe", "skipped") and rec.detail
    assert a.unsubscribe(mail, allow_get=True) is True
    assert seen[0].method == "GET"


def test_unsubscribe_without_header_skipped(store):
    a = make_actions(store, FakeGmail())
    assert a.unsubscribe(make_mail(list_unsubscribe=None)) is False
    assert last_action(store).status == "skipped"


def test_trash_http_error_logged_failed(store):
    svc = FakeGmail(fail={"messages.trash": 404})
    a = make_actions(store, svc)
    assert a.trash("m1") is False
    rec = last_action(store)
    assert (rec.action, rec.status) == ("trash", "failed")
    assert "404" in rec.detail


def test_trash_ok(store):
    svc = FakeGmail()
    assert make_actions(store, svc).trash("m1") is True
    assert svc.named("messages.trash")[0]["id"] == "m1"


def test_create_draft_threads_reply(store):
    svc = FakeGmail()
    a = make_actions(store, svc)
    mail = make_mail(subject="Lunch?")
    assert a.create_draft(mail, "Sure!") == "draft1"
    body = svc.named("drafts.create")[0]["body"]
    assert body["message"]["threadId"] == mail.thread_id
    msg = email.message_from_bytes(base64.urlsafe_b64decode(body["message"]["raw"]))
    assert msg["In-Reply-To"] == "<a@b>" and msg["References"] == "<a@b>"
    assert msg["To"] == "ann@example.com" and msg["Subject"] == "Re: Lunch?"
    assert msg.get_payload(decode=True).decode().strip() == "Sure!"


def test_create_draft_no_double_re_and_failure(store):
    svc = FakeGmail()
    a = make_actions(store, svc)
    a.create_draft(make_mail(subject="RE: x"), "b")
    raw = svc.named("drafts.create")[0]["body"]["message"]["raw"]
    assert email.message_from_bytes(base64.urlsafe_b64decode(raw))["Subject"] == "RE: x"
    bad = make_actions(store, FakeGmail(fail={"drafts.create": 403}))
    assert bad.create_draft(make_mail(), "b") is None
    assert last_action(store).status == "failed"


@pytest.mark.parametrize(
    "mailto",
    [
        "mailto:a@x.com%0ABcc:evil@x.com",
        "mailto:",
        "mailto:not-an-address",
    ],
)
def test_unsubscribe_mailto_header_injection_rejected(store, mailto):
    svc = FakeGmail()
    a = make_actions(store, svc)
    mail = make_mail(list_unsubscribe=UnsubscribeInfo(mailto=mailto))
    assert a.unsubscribe(mail) is False
    assert svc.named("messages.send") == []
    assert svc.named("messages.modify") == []
    assert not store.was_unsubscribed("ann@example.com")
    rec = last_action(store)
    assert (rec.action, rec.status) == ("unsubscribe", "failed") and rec.detail


class _OverlapReq:
    def __init__(self, svc, result):
        self.svc, self.result = svc, result

    def execute(self):
        import time

        with self.svc.guard:
            self.svc.active += 1
            self.svc.max_active = max(self.svc.max_active, self.svc.active)
        time.sleep(0.005)
        with self.svc.guard:
            self.svc.active -= 1
        return self.result


class OverlapGmail(FakeGmail):
    """execute() records how many calls run at the same time."""

    def __init__(self):
        import threading

        super().__init__()
        self.guard = threading.Lock()
        self.active = 0
        self.max_active = 0

    def _call(self, name, kw, result=None):
        return _OverlapReq(self, result if result is not None else {})

    def threads(self):
        return types.SimpleNamespace(get=lambda **kw: _OverlapReq(self, {"messages": []}))


def test_gmail_calls_serialized(store):
    import threading
    from concurrent.futures import ThreadPoolExecutor

    from pigeon.gmail.fetch import GmailFetcher

    svc = OverlapGmail()
    lock = threading.RLock()
    http = httpx.Client(transport=httpx.MockTransport(lambda r: httpx.Response(200)))
    a = GmailActions(svc, store, http, lock=lock)
    f = GmailFetcher(svc, store, "me@x.com", 2000, lock=lock)
    a.ensure_labels()
    jobs = [lambda i=i: a.trash(f"m{i}") for i in range(8)]
    jobs += [lambda i=i: a.label_category(f"m{i}", Category.ad) for i in range(8)]
    jobs += [lambda i=i: f.has_sent_to(f"x{i}@y.com") for i in range(8)]
    with ThreadPoolExecutor(8) as pool:
        list(pool.map(lambda job: job(), jobs))
    assert svc.max_active == 1


def test_gmail_default_lock_is_private(store):
    a = GmailActions(FakeGmail(), store, httpx.Client())
    b = GmailActions(FakeGmail(), store, httpx.Client())
    assert a._lock is not b._lock
