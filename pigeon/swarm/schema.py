"""Domain models shared across the pipeline."""

from datetime import datetime
from enum import StrEnum

from pydantic import BaseModel, Field


class Category(StrEnum):
    personal = "personal"
    work = "work"
    transactional = "transactional"
    notification = "notification"
    newsletter = "newsletter"
    ad = "ad"
    other = "other"


class UnsubscribeInfo(BaseModel):
    https_url: str | None = None
    mailto: str | None = None
    one_click: bool = False


class Signals(BaseModel):
    user_has_sent_to_sender: bool = False
    user_in_to: bool
    thread_started_by_user: bool
    has_list_unsubscribe: bool
    one_click: bool


class MailItem(BaseModel):
    id: str
    thread_id: str
    from_name: str
    from_addr: str  # lowercased
    to: list[str]
    cc: list[str]
    subject: str
    date: datetime
    snippet: str
    body: str
    labels: list[str]
    message_id_header: str | None = None
    list_unsubscribe: UnsubscribeInfo | None = None
    signals: Signals


class Decision(BaseModel):
    mail_id: str
    category: Category
    priority: int = Field(ge=0, le=100)
    flag_today: bool
    needs_reply: bool
    priority_reason: str
    summary: str
    triage_ad_confidence: float = Field(ge=0, le=1)
    verifier_ad_confidence: float | None = Field(default=None, ge=0, le=1)
    delete_candidate: bool
    delete_reason: str | None = None
