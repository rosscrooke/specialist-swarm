import pytest
from pydantic import ValidationError

from pigeon.swarm.schema import Category, Decision


def _decision(**kw):
    base = dict(  # noqa: C408
        mail_id="m1",
        category=Category.work,
        priority=50,
        flag_today=False,
        needs_reply=False,
        priority_reason="r",
        summary="s",
        triage_ad_confidence=0.1,
        verifier_ad_confidence=None,
        delete_candidate=False,
        delete_reason=None,
    )
    base.update(kw)
    return Decision(**base)


def test_decision_ok():
    assert _decision().priority == 50


def test_decision_rejects_priority_out_of_range():
    with pytest.raises(ValidationError):
        _decision(priority=101)
    with pytest.raises(ValidationError):
        _decision(priority=-1)


def test_decision_rejects_confidence_above_one():
    with pytest.raises(ValidationError):
        _decision(triage_ad_confidence=1.1)
    with pytest.raises(ValidationError):
        _decision(verifier_ad_confidence=1.5)
