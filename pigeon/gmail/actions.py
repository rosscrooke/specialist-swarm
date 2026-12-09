"""Every mutation Pigeon performs in the user's Gmail."""

import base64
import logging
import re
import threading
from email.errors import HeaderParseError
from email.message import EmailMessage
from urllib.parse import unquote, urlsplit

import httpx
from googleapiclient.errors import HttpError

from pigeon.store import Store
from pigeon.swarm.schema import Category, MailItem

log = logging.getLogger(__name__)

LABEL_IMPORTANT = "Pigeon/Important"
LABEL_UNSUBSCRIBED = "Pigeon/Unsubscribed"
UNSUB_TIMEOUT = 10.0
_ADDR_RE = re.compile(r"^[^@\s<>,;]+@[^@\s<>,;]+$")
_CONTROL_RE = re.compile(r"[\x00-\x1f\x7f]")


def category_label(category: Category) -> str:
    return f"Pigeon/{category.title()}"


def _raw(msg: EmailMessage) -> str:
    return base64.urlsafe_b64encode(msg.as_bytes()).decode()


def _describe(e: Exception) -> str:
    if isinstance(e, HttpError):
        return f"HTTP {e.status_code}: {e}"
    return f"{type(e).__name__}: {e}"


class GmailActions:
    def __init__(self, service, store: Store, http: httpx.Client, lock=None):
        self.service = service
        self.store = store
        self.http = http
        # googleapiclient/httplib2 is not thread-safe: every execute() runs under this lock,
        # shared with any GmailFetcher that uses the same service.
        self._lock = lock if lock is not None else threading.RLock()
        self._labels: dict[str, str] | None = None

    # -- helpers
    def _execute(self, request):
        with self._lock:
            return request.execute()

    def _fail(self, mail_id: str, action: str, e: Exception) -> None:
        detail = _describe(e)
        log.error("%s failed for %s: %s", action, mail_id, detail)
        self.store.log_action(mail_id, action, "failed", detail)

    def _modify(self, mail_id: str, add: list[str], remove: list[str] | None = None) -> None:
        body: dict = {"addLabelIds": add}
        if remove:
            body["removeLabelIds"] = remove
        self._execute(self.service.users().messages().modify(userId="me", id=mail_id, body=body))

    # -- labels
    def ensure_labels(self) -> dict[str, str]:
        if self._labels is not None:
            return self._labels
        users = self.service.users()
        existing = self._execute(users.labels().list(userId="me")).get("labels", [])
        labels = {lb["name"]: lb["id"] for lb in existing}
        wanted = [LABEL_IMPORTANT, LABEL_UNSUBSCRIBED, *(category_label(c) for c in Category)]
        for name in wanted:
            if name not in labels:
                created = self._execute(users.labels().create(userId="me", body={"name": name}))
                labels[name] = created["id"]
        self._labels = labels
        return labels

    def flag_important(self, mail_id: str) -> bool:
        try:
            ids = self.ensure_labels()
            self._modify(mail_id, [ids[LABEL_IMPORTANT], "STARRED"])
        except HttpError as e:
            self._fail(mail_id, "flag_important", e)
            return False
        self.store.log_action(mail_id, "flag_important", "ok")
        return True

    def label_category(self, mail_id: str, category: Category) -> bool:
        try:
            ids = self.ensure_labels()
            self._modify(mail_id, [ids[category_label(category)]])
        except HttpError as e:
            self._fail(mail_id, "label_category", e)
            return False
        self.store.log_action(mail_id, "label_category", "ok", str(category))
        return True

    # -- unsubscribe
    def unsubscribe(self, mail: MailItem, allow_get: bool = False) -> bool:
        info = mail.list_unsubscribe
        try:
            if info and info.one_click and info.https_url:
                method = "one-click"
                resp = self.http.post(
                    info.https_url, data={"List-Unsubscribe": "One-Click"}, timeout=UNSUB_TIMEOUT
                )
                resp.raise_for_status()
            elif info and info.mailto:
                method = "mailto"
                self._send_unsubscribe_mail(info.mailto)
            elif info and info.https_url and allow_get:
                method = "get"
                resp = self.http.get(info.https_url, timeout=UNSUB_TIMEOUT, follow_redirects=True)
                resp.raise_for_status()
            else:
                reason = (
                    "no List-Unsubscribe header"
                    if not info
                    else "only a plain https link, which requires approval (allow_get)"
                    if info.https_url
                    else "no usable unsubscribe method"
                )
                log.warning("unsubscribe skipped for %s: %s", mail.id, reason)
                self.store.log_action(mail.id, "unsubscribe", "skipped", reason)
                return False
        except (HttpError, httpx.HTTPError, ValueError, HeaderParseError) as e:
            self._fail(mail.id, "unsubscribe", e)
            return False

        self.store.mark_unsubscribed(mail.from_addr)
        self.store.log_action(mail.id, "unsubscribe", "ok", method)
        # Archive only after a successful unsubscribe; an archive failure does not undo it.
        try:
            ids = self.ensure_labels()
            self._modify(mail.id, [ids[LABEL_UNSUBSCRIBED]], ["INBOX"])
        except HttpError as e:
            self._fail(mail.id, "archive", e)
        else:
            self.store.log_action(mail.id, "archive", "ok")
        return True

    def _send_unsubscribe_mail(self, mailto: str) -> None:
        parts = urlsplit(mailto)
        addr = unquote(parts.path)
        if _CONTROL_RE.search(addr) or not _ADDR_RE.match(addr):
            raise ValueError(f"invalid mailto address: {addr!r}")
        # Fixed subject and empty body: never let the sender choose what we write.
        msg = EmailMessage()
        msg["To"] = addr
        msg["Subject"] = "unsubscribe"
        msg.set_content("")
        self._execute(self.service.users().messages().send(userId="me", body={"raw": _raw(msg)}))

    # -- trash / drafts
    def trash(self, mail_id: str) -> bool:
        try:
            self._execute(self.service.users().messages().trash(userId="me", id=mail_id))
        except HttpError as e:
            self._fail(mail_id, "trash", e)
            return False
        self.store.log_action(mail_id, "trash", "ok")
        return True

    def create_draft(self, mail: MailItem, body: str) -> str | None:
        msg = EmailMessage()
        msg["To"] = mail.from_addr
        subject = mail.subject
        msg["Subject"] = subject if subject.lower().startswith("re:") else f"Re: {subject}"
        if mail.message_id_header:
            msg["In-Reply-To"] = mail.message_id_header
            msg["References"] = mail.message_id_header
        msg.set_content(body)
        try:
            draft = self._execute(
                self.service.users()
                .drafts()
                .create(
                    userId="me",
                    body={"message": {"raw": _raw(msg), "threadId": mail.thread_id}},
                )
            )
        except HttpError as e:
            self._fail(mail.id, "create_draft", e)
            return None
        self.store.log_action(mail.id, "create_draft", "ok", draft["id"])
        return draft["id"]
