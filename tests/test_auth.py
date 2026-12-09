import os
import stat
from types import SimpleNamespace as NS

import pytest
from google.auth.exceptions import RefreshError

from pigeon.config import Settings
from pigeon.gmail import auth


def _settings(tmp_path, token=True):
    path = tmp_path / "token.json"
    if token:
        path.write_text("{}")
    return Settings(token_path=path, credentials_path=tmp_path / "credentials.json")


class FakeCreds:
    def __init__(self, valid=False, expired=True, refresh_token="r", error=None):
        self.valid, self.expired, self.refresh_token, self.error = (
            valid, expired, refresh_token, error
        )  # fmt: skip

    def refresh(self, request):
        if self.error:
            raise self.error
        self.valid = True

    def to_json(self):
        return '{"token": "t"}'


@pytest.fixture
def no_flow(monkeypatch):
    monkeypatch.setattr(auth, "build", lambda *a, **kw: "service")
    monkeypatch.setattr(
        auth.InstalledAppFlow,
        "from_client_secrets_file",
        lambda *a, **kw: pytest.fail("interactive flow must not start"),
    )


def _creds(monkeypatch, creds):
    monkeypatch.setattr(auth.Credentials, "from_authorized_user_file", lambda *a, **kw: creds)


def test_noninteractive_refresh_error_raises_auth_required(tmp_path, monkeypatch, no_flow):
    _creds(monkeypatch, FakeCreds(error=RefreshError("invalid_grant")))
    with pytest.raises(auth.AuthRequired, match="pigeon auth"):
        auth.get_service(_settings(tmp_path))


def test_noninteractive_missing_or_unrefreshable_raises(tmp_path, monkeypatch, no_flow):
    with pytest.raises(auth.AuthRequired):
        auth.get_service(_settings(tmp_path, token=False))
    _creds(monkeypatch, FakeCreds(refresh_token=None))
    with pytest.raises(auth.AuthRequired):
        auth.get_service(_settings(tmp_path))


def test_noninteractive_refresh_ok_saves_token(tmp_path, monkeypatch, no_flow):
    _creds(monkeypatch, FakeCreds())
    s = _settings(tmp_path)
    assert auth.get_service(s) == "service"
    assert s.token_path.read_text() == '{"token": "t"}'


def test_interactive_runs_flow_after_refresh_error(tmp_path, monkeypatch):
    monkeypatch.setattr(auth, "build", lambda *a, **kw: "service")
    _creds(monkeypatch, FakeCreds(error=RefreshError("invalid_grant")))
    flow = NS(run_local_server=lambda port: FakeCreds(valid=True))
    monkeypatch.setattr(auth.InstalledAppFlow, "from_client_secrets_file", lambda *a: flow)
    s = _settings(tmp_path)
    assert auth.get_service(s, interactive=True) == "service"
    assert s.token_path.read_text() == '{"token": "t"}'


def test_token_written_0600(tmp_path):
    path = tmp_path / "token.json"
    path.write_text("old")
    os.chmod(path, 0o644)
    auth.write_token(path, "secret")
    assert path.read_text() == "secret"
    assert stat.S_IMODE(path.stat().st_mode) == 0o600
    new = tmp_path / "new.json"
    auth.write_token(new, "s")
    assert stat.S_IMODE(new.stat().st_mode) == 0o600


def test_api_maps_auth_required_to_503(tmp_path, monkeypatch):
    from fastapi import HTTPException

    from pigeon.api import build_deps

    def expired(settings, interactive=False):
        assert interactive is False
        raise auth.AuthRequired()

    monkeypatch.setattr(auth, "get_service", expired)
    s = _settings(tmp_path)
    deps = build_deps(Settings(**{**s.__dict__, "db_path": tmp_path / "p.db"}))
    with pytest.raises(HTTPException) as exc:
        deps.actions()
    assert exc.value.status_code == 503 and exc.value.detail == "run `pigeon auth` first"


def test_cli_prints_auth_required(tmp_path, monkeypatch):
    from pigeon import cli

    def expired(settings, interactive=False):
        raise auth.AuthRequired()

    monkeypatch.setattr(auth, "get_service", expired)
    monkeypatch.setenv("PIGEON_DB_PATH", str(tmp_path / "p.db"))
    with pytest.raises(SystemExit) as exc:
        cli.main(["approve", "1", "--yes"])
    assert exc.value.code == "run `pigeon auth` first"
