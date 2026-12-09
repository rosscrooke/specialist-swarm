import json
from pathlib import Path

import pytest

from pigeon.gmail.fetch import (
    GmailFetcher,
    html_to_text,
    normalize_addr,
    parse_list_unsubscribe,
    parse_message,
)
from pigeon.store import Store

FIX = Path(__file__).parent / "fixtures" / "gmail_messages"


def load(name):
    return json.loads((FIX / f"{name}.json").read_text())


def test_normalize_addr():
    assert normalize_addr('"Bob" <Bob@X.com>') == ("Bob", "bob@x.com")


def test_parse_list_unsubscribe_one_click():
    info = parse_list_unsubscribe("<https://u.com/x>", "List-Unsubscribe=One-Click")
    assert info.one_click is True and info.https_url == "https://u.com/x"


def test_parse_list_unsubscribe_get_only():
    info = parse_list_unsubscribe("<https://u.com/x>", None)
    assert info.one_click is False and info.https_url == "https://u.com/x"


def test_parse_list_unsubscribe_mailto():
    info = parse_list_unsubscribe("<mailto:u@x.com>", "List-Unsubscribe=One-Click")
    assert info.mailto == "mailto:u@x.com" and info.https_url is None and not info.one_click


def test_parse_list_unsubscribe_malformed():
    assert parse_list_unsubscribe("garbage, <>", None) is None
    assert parse_list_unsubscribe(None, None) is None


def test_html_to_text_drops_script_style():
    t = html_to_text("<style>a{}</style><script>x()</script><p>Hi <b>there</b></p>")
    assert "x()" not in t and "a{}" not in t and "Hi" in t and "<" not in t


def test_parse_message_plain():
    m = parse_message(load("plain"), "Me@X.com", 2000)
    assert m.id == "m1" and m.thread_id == "t_m1"
    assert m.from_name == "Alice A" and m.from_addr == "alice@example.com"
    assert m.to == ["me@x.com", "o@y.com"] and m.cc == ["c@z.com"]
    assert m.body == "Hi there, plain body."
    assert m.date.tzinfo is not None
    assert m.message_id_header == "<m1@example.com>"
    assert m.labels == ["INBOX", "UNREAD"]
    assert m.signals.user_in_to is True
    assert m.signals.thread_started_by_user is False
    assert m.signals.has_list_unsubscribe is False and m.signals.one_click is False


def test_parse_message_multipart_prefers_plain():
    assert parse_message(load("multipart_alternative"), "me@x.com", 2000).body == "PLAINVERSION"


def test_parse_message_html_only_and_truncation():
    m = parse_message(load("html_only"), "me@x.com", 2000)
    assert "<" not in m.body and "x()" not in m.body and "word" in m.body
    assert len(m.body) <= 2000


def test_parse_message_signals_unsub():
    m = parse_message(load("oneclick"), "me@x.com", 2000)
    assert m.signals.has_list_unsubscribe and m.signals.one_click
    g = parse_message(load("get_only"), "me@x.com", 2000)
    assert g.signals.has_list_unsubscribe and not g.signals.one_click
    bad = parse_message(load("malformed"), "me@x.com", 2000)
    assert not bad.signals.has_list_unsubscribe and bad.list_unsubscribe is None


def test_parse_message_date_fallback():
    raw = load("plain")
    raw["payload"]["headers"] = [h for h in raw["payload"]["headers"] if h["name"] != "Date"]
    m = parse_message(raw, "me@x.com", 2000)
    assert m.date.tzinfo is not None and m.date.year == 2026


def test_parse_message_latin1_does_not_raise():
    m = parse_message(load("latin1"), "me@x.com", 2000)
    assert m.body == "café crème"


class _Call:
    def __init__(self, fake, result):
        self.fake, self.result = fake, result

    def execute(self):
        self.fake.calls += 1
        return self.result


class FakeGmail:
    def __init__(self, sent=None):
        self.calls = 0
        self.sent = sent or {"messages": []}

    def users(self):
        return self

    def messages(self):
        return self

    def list(self, **kw):
        return _Call(self, self.sent)


def test_has_sent_to_uses_cache(tmp_path):
    svc = FakeGmail({"messages": [{"id": "s1"}]})
    f = GmailFetcher(svc, Store(tmp_path / "t.db"), "me@x.com", 2000)
    assert f.has_sent_to("A@x.com") is True
    assert svc.calls == 1
    assert f.has_sent_to("a@x.com") is True
    assert svc.calls == 1


def test_has_sent_to_does_not_cache_false(tmp_path):
    svc = FakeGmail()
    store = Store(tmp_path / "t.db")
    f = GmailFetcher(svc, store, "me@x.com", 2000)
    assert f.has_sent_to("a@x.com") is False
    assert f.has_sent_to("a@x.com") is False
    assert svc.calls == 2
    assert store.get_sent_cache("a@x.com") is None


def test_has_sent_to_caches_true(tmp_path):
    svc = FakeGmail({"messages": [{"id": "s1"}]})
    f = GmailFetcher(svc, Store(tmp_path / "t.db"), "me@x.com", 2000)
    assert f.has_sent_to("a@x.com") is True
    assert f.has_sent_to("a@x.com") is True
    assert svc.calls == 1


@pytest.mark.parametrize("addr", ["a@b.com OR x", "", "x y@z.com"])
def test_has_sent_to_rejects_unsafe_addr(tmp_path, addr):
    svc = FakeGmail()
    store = Store(tmp_path / "t.db")
    f = GmailFetcher(svc, store, "me@x.com", 2000)
    assert f.has_sent_to(addr) is True
    assert svc.calls == 0
    assert store.get_sent_cache(addr.lower()) is None


class FullFake:
    """Paged list + get + threads.get."""

    def __init__(self):
        self.pages = {
            None: {"messages": [{"id": "m1"}, {"id": "m4"}], "nextPageToken": "p2"},
            "p2": {"messages": [{"id": "m5"}]},
        }
        self.queries = []
        self._raw = {"m1": load("plain"), "m4": load("oneclick"), "m5": load("get_only")}

    def users(self):
        return self

    def messages(self):
        self._kind = "messages"
        return self

    def threads(self):
        self._kind = "threads"
        return self

    def list(self, **kw):
        self.queries.append(kw["q"])
        return _Call2(
            self.pages[kw.get("pageToken")] if "in:inbox" in kw["q"] else {"messages": []}
        )

    def get(self, **kw):
        if self._kind == "threads":
            frm = "me@x.com" if kw["id"] == "t_m4" else "Bob <b@y.com>"
            return _Call2(
                {"messages": [{"payload": {"headers": [{"name": "From", "value": frm}]}}]}
            )
        return _Call2(self._raw[kw["id"]])


class _Call2:
    def __init__(self, r):
        self.r = r

    def execute(self):
        return self.r


def test_fetch_recent_pages_and_signals(tmp_path):
    svc = FullFake()
    f = GmailFetcher(svc, Store(tmp_path / "t.db"), "me@x.com", 2000)
    items = f.fetch_recent(24, 3, now=1_765_000_000.5)
    assert [i.id for i in items] == ["m1", "m4", "m5"]
    assert svc.queries[0] == f"in:inbox after:{1_765_000_000 - 24 * 3600}"
    assert [i.signals.thread_started_by_user for i in items] == [False, True, False]
    assert all(i.signals.user_has_sent_to_sender is False for i in items)
    assert len(f.fetch_recent(24, 2)) == 2


def _http_error(status):
    import types

    from googleapiclient.errors import HttpError

    return HttpError(resp=types.SimpleNamespace(status=status, reason="Err"), content=b"")


class _Raise:
    def __init__(self, status):
        self.status = status

    def execute(self):
        raise _http_error(self.status)


class GoneFake(FullFake):
    def __init__(self, gone_message=None, gone_thread=None, status=404):
        super().__init__()
        self.gone_message, self.gone_thread, self.status = gone_message, gone_thread, status

    def get(self, **kw):
        if self._kind == "messages" and kw["id"] == self.gone_message:
            return _Raise(self.status)
        if self._kind == "threads" and kw["id"] == self.gone_thread:
            return _Raise(self.status)
        return super().get(**kw)


def test_fetch_skips_deleted_message(tmp_path):
    store = Store(tmp_path / "t.db")
    f = GmailFetcher(GoneFake(gone_message="m4"), store, "me@x.com", 2000)
    assert [i.id for i in f.fetch_recent(24, 3)] == ["m1", "m5"]
    f = GmailFetcher(GoneFake(gone_thread="t_m4"), store, "me@x.com", 2000)
    assert [i.id for i in f.fetch_recent(24, 3)] == ["m1", "m5"]


def test_fetch_other_http_errors_propagate(tmp_path):
    from googleapiclient.errors import HttpError

    svc = GoneFake(gone_message="m4", status=500)
    f = GmailFetcher(svc, Store(tmp_path / "t.db"), "me@x.com", 2000)
    with pytest.raises(HttpError):
        f.fetch_recent(24, 3)
