"""Turn raw Gmail API messages into MailItems and fill history signals."""

from __future__ import annotations

import base64
import re
import threading
import time
from datetime import UTC, datetime
from email.utils import getaddresses, parseaddr, parsedate_to_datetime
from html.parser import HTMLParser
from typing import ClassVar

from googleapiclient.errors import HttpError

from pigeon.store import Store
from pigeon.swarm.schema import MailItem, Signals, UnsubscribeInfo

_SAFE_ADDR = re.compile(r'^[^\s<>"()]+@[^\s<>"()]+$')


def normalize_addr(value: str) -> tuple[str, str]:
    name, addr = parseaddr(value or "")
    return name, addr.lower()


def parse_list_unsubscribe(header: str | None, post_header: str | None) -> UnsubscribeInfo | None:
    if not header:
        return None
    https_url = mailto = None
    for entry in re.findall(r"<([^<>]*)>", header):
        entry = entry.strip()
        low = entry.lower()
        if low.startswith("https://") and https_url is None:
            https_url = entry
        elif low.startswith("mailto:") and mailto is None:
            mailto = entry
    if not https_url and not mailto:
        return None
    one_click = bool(https_url) and "list-unsubscribe=one-click" in (post_header or "").lower()
    return UnsubscribeInfo(https_url=https_url, mailto=mailto, one_click=one_click)


class _TextExtractor(HTMLParser):
    _SKIP: ClassVar[set[str]] = {"script", "style"}
    _BREAK: ClassVar[set[str]] = {"p", "br", "div", "li", "tr", "h1", "h2", "h3", "h4", "h5", "h6"}

    def __init__(self) -> None:
        super().__init__(convert_charrefs=True)
        self.parts: list[str] = []
        self._skip_depth = 0

    def handle_starttag(self, tag, attrs):
        if tag in self._SKIP:
            self._skip_depth += 1
        elif tag in self._BREAK:
            self.parts.append(" ")

    def handle_endtag(self, tag):
        if tag in self._SKIP and self._skip_depth:
            self._skip_depth -= 1

    def handle_data(self, data):
        if not self._skip_depth:
            self.parts.append(data)


def html_to_text(html: str) -> str:
    p = _TextExtractor()
    p.feed(html)
    p.close()
    return re.sub(r"\s+", " ", "".join(p.parts)).strip()


def _headers(part: dict) -> dict[str, str]:
    return {h["name"].lower(): h["value"] for h in part.get("headers", [])}


def _decode_part(part: dict) -> str:
    data = part.get("body", {}).get("data")
    if not data:
        return ""
    raw = base64.urlsafe_b64decode(data + "=" * (-len(data) % 4))
    m = re.search(
        r'charset\s*=\s*"?([\w.\-]+)', _headers(part).get("content-type", ""), re.IGNORECASE
    )
    charset = m.group(1) if m else "utf-8"
    try:
        return raw.decode(charset, errors="replace")
    except LookupError:
        return raw.decode("utf-8", errors="replace")


def _find_part(part: dict, mime: str) -> str | None:
    if part.get("mimeType") == mime and part.get("body", {}).get("data"):
        return _decode_part(part)
    for sub in part.get("parts", []):
        found = _find_part(sub, mime)
        if found is not None:
            return found
    return None


def _extract_body(payload: dict) -> str:
    text = _find_part(payload, "text/plain")
    if text is not None:
        return text
    html = _find_part(payload, "text/html")
    return html_to_text(html) if html is not None else ""


def _addr_list(value: str | None) -> list[str]:
    return [a.lower() for _, a in getaddresses([value or ""]) if a]


def _parse_date(h: dict[str, str], raw: dict) -> datetime:
    try:
        dt = parsedate_to_datetime(h["date"])
        if dt.tzinfo is None:
            dt = dt.replace(tzinfo=UTC)
        return dt
    except (KeyError, TypeError, ValueError, IndexError):
        return datetime.fromtimestamp(int(raw.get("internalDate", 0)) / 1000, tz=UTC)


def parse_message(raw: dict, user_email: str, body_limit: int) -> MailItem:
    payload = raw.get("payload", {})
    h = _headers(payload)
    name, addr = normalize_addr(h.get("from", ""))
    to = _addr_list(h.get("to"))
    unsub = parse_list_unsubscribe(h.get("list-unsubscribe"), h.get("list-unsubscribe-post"))
    return MailItem(
        id=raw["id"],
        thread_id=raw.get("threadId", raw["id"]),
        from_name=name,
        from_addr=addr,
        to=to,
        cc=_addr_list(h.get("cc")),
        subject=h.get("subject", ""),
        date=_parse_date(h, raw),
        snippet=raw.get("snippet", ""),
        body=_extract_body(payload)[:body_limit],
        labels=list(raw.get("labelIds", [])),
        message_id_header=h.get("message-id"),
        list_unsubscribe=unsub,
        signals=Signals(
            user_in_to=user_email.lower() in to,
            thread_started_by_user=False,
            has_list_unsubscribe=unsub is not None,
            one_click=bool(unsub and unsub.one_click),
        ),
    )


class GmailFetcher:
    def __init__(self, service, store: Store, user_email: str, body_limit: int, lock=None):
        self.service = service
        self.store = store
        self.user_email = user_email.lower()
        self.body_limit = body_limit
        # Shared with GmailActions on the same service: httplib2 is not thread-safe.
        self._lock = lock if lock is not None else threading.RLock()

    def _execute(self, request):
        with self._lock:
            return request.execute()

    def has_sent_to(self, addr: str) -> bool:
        addr = addr.lower()
        if not _SAFE_ADDR.match(addr):
            return True  # fail-safe: blocks auto-unsubscribe, no query built from junk
        if self.store.get_sent_cache(addr):
            return True
        resp = self._execute(
            self.service.users().messages().list(userId="me", q=f"in:sent to:{addr}", maxResults=1)
        )
        has_sent = bool(resp.get("messages"))
        if has_sent:  # never cache False: the user may write to this sender later
            self.store.set_sent_cache(addr, True)
        return has_sent

    def _thread_started_by_user(self, thread_id: str) -> bool:
        thread = self._execute(
            self.service.users()
            .threads()
            .get(
                userId="me",
                id=thread_id,
                format="metadata",
                metadataHeaders=["From"],
            )
        )
        msgs = thread.get("messages", [])
        if not msgs:
            return False
        first = _headers(msgs[0].get("payload", {}))
        return normalize_addr(first.get("from", ""))[1] == self.user_email

    def fetch_recent(
        self, lookback_hours: int, max_results: int, now: float | None = None
    ) -> list[MailItem]:
        now = time.time() if now is None else now
        query = f"in:inbox after:{int(now) - lookback_hours * 3600}"  # epoch seconds
        ids: list[str] = []
        page_token = None
        while len(ids) < max_results:
            resp = self._execute(
                self.service.users()
                .messages()
                .list(
                    userId="me",
                    q=query,
                    maxResults=min(100, max_results - len(ids)),
                    pageToken=page_token,
                )
            )
            ids.extend(m["id"] for m in resp.get("messages", []))
            page_token = resp.get("nextPageToken")
            if not page_token:
                break
        items: list[MailItem] = []
        for mid in ids[:max_results]:
            try:
                raw = self._execute(
                    self.service.users().messages().get(userId="me", id=mid, format="full")
                )
                item = parse_message(raw, self.user_email, self.body_limit)
                item.signals.thread_started_by_user = self._thread_started_by_user(item.thread_id)
            except HttpError as e:
                if e.status_code != 404:
                    raise
                continue  # deleted between list and get
            item.signals.user_has_sent_to_sender = self.has_sent_to(item.from_addr)
            items.append(item)
        return items
