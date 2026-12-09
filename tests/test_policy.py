from datetime import UTC, datetime

import pytest

from pigeon.policy import UnsubAction, evaluate_unsubscribe
from pigeon.swarm.schema import Category, Decision, MailItem, Signals, UnsubscribeInfo

T = 0.9


def make_mail(unsub="default", sent=False) -> MailItem:
    if unsub == "default":
        unsub = UnsubscribeInfo(https_url="https://x.test/u", one_click=True)
    return MailItem(
        id="m1", thread_id="t1", from_name="Shop", from_addr="shop@x.test",
        to=["me@x.test"], cc=[], subject="Sale", date=datetime(2026, 1, 1, tzinfo=UTC),
        snippet="", body="", labels=[], list_unsubscribe=unsub,
        signals=Signals(
            user_has_sent_to_sender=sent, user_in_to=True, thread_started_by_user=False,
            has_list_unsubscribe=unsub is not None, one_click=bool(unsub and unsub.one_click),
        ),
    )


def make_decision(category=Category.ad, triage=0.95, verifier=0.93) -> Decision:
    return Decision(
        mail_id="m1", category=category, priority=10, flag_today=False, needs_reply=False,
        priority_reason="", summary="", triage_ad_confidence=triage,
        verifier_ad_confidence=verifier, delete_candidate=False,
    )


def test_all_four_pass_is_auto():
    assert evaluate_unsubscribe(make_mail(), make_decision(), T) == (UnsubAction.AUTO, [])


@pytest.mark.parametrize(
    ("mail", "decision", "reason"),
    [
        (
            make_mail(UnsubscribeInfo(https_url="https://x.test/u")),
            make_decision(),
            "no one-click or mailto unsubscribe",
        ),
        (make_mail(sent=True), make_decision(), "user has written to this sender"),
        (make_mail(), make_decision(triage=0.85), "triage confidence 0.85 < 0.9"),
        (make_mail(), make_decision(verifier=0.8), "verifier confidence 0.80 < 0.9"),
    ],
)
def test_each_check_failing_goes_to_approval(mail, decision, reason):
    assert evaluate_unsubscribe(mail, decision, T) == (UnsubAction.APPROVAL, [reason])


def test_get_only_goes_to_approval():
    mail = make_mail(UnsubscribeInfo(https_url="https://x.test/u", one_click=False))
    action, reasons = evaluate_unsubscribe(mail, make_decision(), T)
    assert action == UnsubAction.APPROVAL
    assert len(reasons) == 1


def test_mailto_only_can_be_auto():
    mail = make_mail(UnsubscribeInfo(mailto="mailto:u@x.test"))
    assert evaluate_unsubscribe(mail, make_decision(), T) == (UnsubAction.AUTO, [])


def test_no_header_is_none():
    assert evaluate_unsubscribe(make_mail(None), make_decision(), T) == (
        UnsubAction.NONE,
        ["no List-Unsubscribe header"],
    )


def test_verifier_missing_goes_to_approval():
    assert evaluate_unsubscribe(make_mail(), make_decision(verifier=None), T) == (
        UnsubAction.APPROVAL,
        ["verifier confidence missing"],
    )


def test_threshold_boundary():
    d = make_decision(triage=0.9, verifier=0.9)
    assert evaluate_unsubscribe(make_mail(), d, T) == (UnsubAction.AUTO, [])


def test_non_ad_is_none():
    d = make_decision(category=Category.work, triage=0.1, verifier=None)
    assert evaluate_unsubscribe(make_mail(), d, T) == (UnsubAction.NONE, [])


def test_candidate_by_triage_confidence_alone():
    d = make_decision(category=Category.newsletter, triage=0.5, verifier=0.95)
    action, reasons = evaluate_unsubscribe(make_mail(), d, T)
    assert action == UnsubAction.APPROVAL
    assert reasons == ["triage confidence 0.50 < 0.9"]


def test_mailto_domain_mismatch_goes_to_approval():
    mail = make_mail(UnsubscribeInfo(mailto="mailto:victim@other.org?subject=hi"))
    mail.from_addr = "shop@brand.com"
    assert evaluate_unsubscribe(mail, make_decision(), T) == (
        UnsubAction.APPROVAL,
        ["mailto domain differs from sender"],
    )


def test_mailto_same_registrable_domain_auto():
    mail = make_mail(UnsubscribeInfo(mailto="mailto:unsub@List.Brand.com"))
    mail.from_addr = "deals@news.brand.com"
    assert evaluate_unsubscribe(mail, make_decision(), T) == (UnsubAction.AUTO, [])


def test_one_click_passes_even_with_foreign_mailto():
    info = UnsubscribeInfo(
        https_url="https://x.test/u", mailto="mailto:a@other.org", one_click=True
    )
    assert evaluate_unsubscribe(make_mail(info), make_decision(), T) == (UnsubAction.AUTO, [])
