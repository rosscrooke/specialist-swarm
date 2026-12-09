"""Gmail OAuth: installed-app flow with a cached, refreshable token."""

from __future__ import annotations

import os
from pathlib import Path

from google.auth.exceptions import RefreshError
from google.auth.transport.requests import Request
from google.oauth2.credentials import Credentials
from google_auth_oauthlib.flow import InstalledAppFlow
from googleapiclient.discovery import build

from pigeon.config import Settings

SCOPES = [
    "https://www.googleapis.com/auth/gmail.modify",
    "https://www.googleapis.com/auth/gmail.compose",
]

AUTH_HINT = "run `pigeon auth` first"


class AuthRequired(RuntimeError):
    """No usable Gmail token, and the interactive sign-in may not run here."""

    def __init__(self, message: str = AUTH_HINT) -> None:
        super().__init__(message)


def write_token(path: Path, text: str) -> None:
    """Write the token readable by the owner only (0600), even if the file already existed."""
    fd = os.open(path, os.O_WRONLY | os.O_CREAT | os.O_TRUNC, 0o600)
    with os.fdopen(fd, "w") as f:
        f.write(text)
    os.chmod(path, 0o600)


def get_service(settings: Settings, interactive: bool = False):
    """Only `pigeon auth` passes interactive=True and may open the browser sign-in."""
    creds = None
    if settings.token_path.exists():
        creds = Credentials.from_authorized_user_file(str(settings.token_path), SCOPES)
    if not creds or not creds.valid:
        refreshed = False
        if creds and creds.expired and creds.refresh_token:
            try:
                creds.refresh(Request())
                refreshed = True
            except RefreshError as e:
                if not interactive:
                    raise AuthRequired() from e
        if not refreshed:
            if not interactive:
                raise AuthRequired()
            flow = InstalledAppFlow.from_client_secrets_file(str(settings.credentials_path), SCOPES)
            creds = flow.run_local_server(port=0)
        write_token(settings.token_path, creds.to_json())
    return build("gmail", "v1", credentials=creds)
