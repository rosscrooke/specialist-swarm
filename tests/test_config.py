from pathlib import Path

from pigeon.config import Settings


def test_defaults():
    s = Settings()
    assert s.db_path == Path("pigeon.db")
    assert s.batch_size == 40
    assert s.ad_threshold == 0.9
    assert s.lookback_hours == 24
    assert s.backfill_max == 200
    assert s.body_limit == 2000


def test_from_env_overrides(monkeypatch):
    monkeypatch.setenv("PIGEON_AD_THRESHOLD", "0.95")
    assert Settings.from_env().ad_threshold == 0.95
