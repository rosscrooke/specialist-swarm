"""Unsubscribe policy gate: auto-unsubscribe, ask the user, or leave alone."""

from enum import StrEnum
from urllib.parse import unquote, urlsplit

from pigeon.swarm.schema import Category, Decision, MailItem

CANDIDATE_CONFIDENCE = 0.5


def _registrable(domain: str) -> str:
    """Heuristic registrable domain: the last two DNS labels, lowercased."""
    return ".".join(domain.strip().strip(".").lower().split(".")[-2:])


def _domain(addr: str) -> str:
    return addr.rpartition("@")[2]


def mailto_matches_sender(mailto: str, from_addr: str) -> bool:
    """True if the mailto address shares the sender's registrable domain."""
    addr = unquote(urlsplit(mailto).path)
    target, sender = _domain(addr), _domain(from_addr)
    return bool(target and sender) and _registrable(target) == _registrable(sender)


class UnsubAction(StrEnum):
    AUTO = "auto"
    APPROVAL = "approval"
    NONE = "none"


def evaluate_unsubscribe(
    mail: MailItem, decision: Decision, threshold: float
) -> tuple[UnsubAction, list[str]]:
    """Return the action plus one reason per failed check (empty for AUTO)."""
    is_candidate = (
        decision.category == Category.ad
        or decision.triage_ad_confidence >= CANDIDATE_CONFIDENCE
    )
    if not is_candidate:
        return UnsubAction.NONE, []

    info = mail.list_unsubscribe
    if info is None:
        return UnsubAction.NONE, ["no List-Unsubscribe header"]

    reasons: list[str] = []
    if not (info.one_click or info.mailto):
        reasons.append("no one-click or mailto unsubscribe")
    elif not info.one_click and not mailto_matches_sender(info.mailto, mail.from_addr):
        reasons.append("mailto domain differs from sender")
    if mail.signals.user_has_sent_to_sender:
        reasons.append("user has written to this sender")
    if decision.triage_ad_confidence < threshold:
        reasons.append(
            f"triage confidence {decision.triage_ad_confidence:.2f} < {threshold:g}"
        )
    verifier = decision.verifier_ad_confidence
    if verifier is None:
        reasons.append("verifier confidence missing")
    elif verifier < threshold:
        reasons.append(f"verifier confidence {verifier:.2f} < {threshold:g}")

    return (UnsubAction.APPROVAL, reasons) if reasons else (UnsubAction.AUTO, [])
