"""
Local web UI for the Deal Desk swarm.

Runs the coordinator session in the background, streams its events to the
browser over Server-Sent Events, and serves the finished deliverables. It can
also replay any past session from its stored event history (no new agent run,
no model cost) — handy for rehearsing the demo.

Needs the agents created by the setup scripts (.environment_id,
.specialist_ids.json, .coordinator_id). Reads ANTHROPIC_API_KEY from `.env`.

Usage:
    python server.py            # then open http://127.0.0.1:8000
"""

import json
import os
import threading
import time
import uuid
from datetime import datetime, timezone
from http import HTTPStatus
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path
from urllib.parse import unquote, urlparse

from anthropic import Anthropic
from dotenv import load_dotenv

ROOT = Path(__file__).resolve().parent
os.chdir(ROOT)  # the setup scripts use paths relative to the repo root

from create_coordinator import COORDINATOR_MODEL, COORDINATOR_NAME  # noqa: E402
from create_specialists import SPECIALISTS  # noqa: E402
from run_deal_desk import (  # noqa: E402
    RFP_PATH,
    build_user_message,
    download_session_files,
    load_inputs_as_context,
)
from upload_skills import SKILL_TO_SPECIALIST  # noqa: E402

WEB_DIR = ROOT / "web"
OUTPUT_DIR = ROOT / "outputs"
HISTORY_PATH = OUTPUT_DIR / "sessions.json"
CONSOLE_URL = "https://platform.claude.com/sessions/{}"
REQUIRED_FILES = [".environment_id", ".specialist_ids.json", ".coordinator_id"]

# Event types that are noise for the UI.
SKIPPED_EVENTS = {
    "span.model_request_start",
    "span.model_request_end",
    "agent.tool_result",
    "user.message",
}


# --------------------------------------------------------------------------- #
# Event normalisation
# --------------------------------------------------------------------------- #

def _now_iso() -> str:
    return datetime.now(timezone.utc).isoformat()


def _text(content) -> str:
    if not isinstance(content, list):
        return ""
    return "\n".join(
        b.get("text", "") for b in content if isinstance(b, dict) and b.get("type") == "text"
    )


def _tool_summary(name: str | None, tool_input) -> str:
    if not isinstance(tool_input, dict):
        return ""
    for key in ("command", "file_path", "path", "pattern", "url", "query"):
        if key in tool_input:
            return str(tool_input[key])[:240]
    return json.dumps(tool_input)[:240]


def simplify(event) -> dict | None:
    """Turn an SDK event into the small JSON shape the browser consumes."""
    d = event.model_dump(mode="json")
    etype = d.get("type")
    if etype in SKIPPED_EVENTS:
        return None
    out = {"type": etype, "ts": d.get("processed_at") or _now_iso()}
    for key in (
        "agent_name", "session_thread_id",
        "to_agent_name", "to_session_thread_id",
        "from_agent_name", "from_session_thread_id",
        "name",
    ):
        if d.get(key) is not None:
            out[key] = d[key]
    if "content" in d:
        out["text"] = _text(d["content"])
    if etype == "agent.tool_use":
        out["summary"] = _tool_summary(d.get("name"), d.get("input"))
    if etype in ("session.status_idle", "session.thread_status_idle"):
        out["stop_reason"] = (d.get("stop_reason") or {}).get("type")
    if etype == "session.usage":
        usage = d.get("usage") or {}
        cache_creation = usage.get("cache_creation") or {}
        out["usage"] = {
            "input_tokens": (usage.get("input_tokens") or 0)
            + (usage.get("cache_read_input_tokens") or 0)
            + sum(v or 0 for v in cache_creation.values()),
            "output_tokens": usage.get("output_tokens") or 0,
            "active_seconds": usage.get("active_seconds"),
        }
    return out


def app_event(etype: str, **fields) -> dict:
    return {"type": f"app.{etype}", "ts": _now_iso(), **fields}


# --------------------------------------------------------------------------- #
# Runs (live sessions and replays) with a replayable event buffer
# --------------------------------------------------------------------------- #

class Run:
    def __init__(self, kind: str):
        self.id = uuid.uuid4().hex[:12]
        self.kind = kind
        self.events: list[dict] = []
        self.done = False
        self.cond = threading.Condition()

    def emit(self, event: dict) -> None:
        with self.cond:
            event["seq"] = len(self.events)
            self.events.append(event)
            self.cond.notify_all()

    def finish(self) -> None:
        with self.cond:
            self.done = True
            self.cond.notify_all()


RUNS: dict[str, Run] = {}
RUNS_LOCK = threading.Lock()
ACTIVE_LIVE: Run | None = None


def _read_history() -> list[dict]:
    try:
        return json.loads(HISTORY_PATH.read_text())
    except (OSError, ValueError):
        return []


def _record_history(session_id: str, title: str) -> None:
    history = [h for h in _read_history() if h.get("session_id") != session_id]
    history.insert(0, {"session_id": session_id, "title": title, "started_at": _now_iso()})
    OUTPUT_DIR.mkdir(exist_ok=True)
    HISTORY_PATH.write_text(json.dumps(history[:50], indent=2))


def _rfp_title(rfp_text: str | None) -> str:
    text = rfp_text if rfp_text is not None else RFP_PATH.read_text()
    for line in text.splitlines():
        line = line.strip()
        if line.startswith("#"):
            return line.lstrip("# ").strip()[:80]
    return "Custom RFP"


def _emit_files(run: Run, session_id: str, paths: list[Path]) -> None:
    run.emit(app_event(
        "files",
        files=[
            {"name": p.name, "url": f"/outputs/{session_id}/{p.name}", "size": p.stat().st_size}
            for p in paths
        ],
    ))


def live_worker(run: Run, rfp_text: str | None) -> None:
    global ACTIVE_LIVE
    try:
        client = Anthropic()
        coordinator_id = Path(".coordinator_id").read_text().strip()
        environment_id = Path(".environment_id").read_text().strip()
        title = _rfp_title(rfp_text)

        session = client.beta.sessions.create(
            agent=coordinator_id,
            environment_id=environment_id,
            title=f"Deal Desk — {title}"[:120],
        )
        Path(".last_session_id").write_text(session.id)
        _record_history(session.id, title)
        run.emit(app_event(
            "session", session_id=session.id, title=title,
            console_url=CONSOLE_URL.format(session.id), replay=False,
        ))

        transcript: list[str] = []
        user_message = build_user_message(load_inputs_as_context(rfp_text))
        with client.beta.sessions.events.stream(session.id) as stream:
            client.beta.sessions.events.send(
                session.id,
                events=[{"type": "user.message", "content": [{"type": "text", "text": user_message}]}],
            )
            for event in stream:
                simple = simplify(event)
                if simple:
                    run.emit(simple)
                    if simple["type"] == "agent.message":
                        transcript.append(simple.get("text", ""))
                if event.type == "session.status_terminated":
                    break
                if event.type == "session.status_idle" and (
                    simple and simple.get("stop_reason") != "requires_action"
                ):
                    break

        out_dir = OUTPUT_DIR / session.id
        run.emit(app_event("collecting"))
        paths = download_session_files(client, session.id, out_dir)
        transcript_path = out_dir / "coordinator-transcript.txt"
        transcript_path.write_text("\n\n".join(transcript))
        _emit_files(run, session.id, paths + [transcript_path])
    except Exception as exc:  # surface any failure in the UI
        run.emit(app_event("error", message=f"{type(exc).__name__}: {exc}"))
    finally:
        run.emit(app_event("done"))
        run.finish()
        with RUNS_LOCK:
            if ACTIVE_LIVE is run:
                ACTIVE_LIVE = None


def replay_worker(run: Run, session_id: str, speed: float) -> None:
    try:
        client = Anthropic()
        events = list(client.beta.sessions.events.list(session_id, order="asc"))
        title = next(
            (h["title"] for h in _read_history() if h.get("session_id") == session_id),
            "Past deal",
        )
        run.emit(app_event(
            "session", session_id=session_id, title=title,
            console_url=CONSOLE_URL.format(session_id), replay=True, speed=speed,
        ))
        previous = None
        for event in events:
            simple = simplify(event)
            if not simple:
                continue
            ts = datetime.fromisoformat(simple["ts"])
            if previous is not None:
                # Compress real time, and cap long silences so the replay keeps moving.
                time.sleep(min(max((ts - previous).total_seconds(), 0) / speed, 1.2))
            previous = ts
            run.emit(simple)

        out_dir = OUTPUT_DIR / session_id
        paths = sorted(out_dir.glob("*")) if out_dir.exists() else []
        if not paths:
            run.emit(app_event("collecting"))
            paths = download_session_files(client, session_id, out_dir)
        _emit_files(run, session_id, paths)
    except Exception as exc:
        run.emit(app_event("error", message=f"{type(exc).__name__}: {exc}"))
    finally:
        run.emit(app_event("done"))
        run.finish()


def start_run(kind: str, target, *args) -> Run:
    run = Run(kind)
    with RUNS_LOCK:
        RUNS[run.id] = run
    threading.Thread(target=target, args=(run, *args), daemon=True).start()
    return run


# --------------------------------------------------------------------------- #
# HTTP
# --------------------------------------------------------------------------- #

def config_payload() -> dict:
    missing = [f for f in REQUIRED_FILES if not Path(f).exists()]
    if not os.environ.get("ANTHROPIC_API_KEY"):
        missing.insert(0, "ANTHROPIC_API_KEY")
    skill_for = {v: k for k, v in SKILL_TO_SPECIALIST.items()}
    return {
        "ready": not missing,
        "missing": missing,
        "base_url": os.environ.get("ANTHROPIC_BASE_URL"),
        "coordinator": {"name": COORDINATOR_NAME, "model": COORDINATOR_MODEL, "skill": "docx"},
        "specialists": [
            {
                "key": s["key"],
                "name": s["name"],
                "model": s["model"],
                "skill": skill_for.get(s["key"], "product-overview.md"),
            }
            for s in SPECIALISTS
        ],
        "rfp": {"name": RFP_PATH.name, "title": _rfp_title(None), "text": RFP_PATH.read_text()},
    }


def sessions_payload() -> list[dict]:
    history = _read_history()
    last = Path(".last_session_id")
    if last.exists():
        sid = last.read_text().strip()
        if sid and all(h.get("session_id") != sid for h in history):
            history.append({"session_id": sid, "title": "Last CLI run", "started_at": None})
    return history


STATIC_TYPES = {
    ".html": "text/html; charset=utf-8",
    ".js": "text/javascript; charset=utf-8",
    ".css": "text/css; charset=utf-8",
    ".docx": "application/vnd.openxmlformats-officedocument.wordprocessingml.document",
    ".txt": "text/plain; charset=utf-8",
    ".md": "text/markdown; charset=utf-8",
    ".pdf": "application/pdf",
}


class Handler(BaseHTTPRequestHandler):
    server_version = "DealDesk/1.0"

    def log_message(self, fmt, *args):  # keep the console quiet except errors
        if not str(args[1] if len(args) > 1 else "").startswith(("2", "3")):
            super().log_message(fmt, *args)

    # -- helpers ------------------------------------------------------------ #
    def _json(self, payload, status=HTTPStatus.OK):
        body = json.dumps(payload).encode()
        self.send_response(status)
        self.send_header("Content-Type", "application/json")
        self.send_header("Content-Length", str(len(body)))
        self.end_headers()
        self.wfile.write(body)

    def _file(self, path: Path, download: bool = False):
        if not path.is_file():
            return self._json({"error": "not found"}, HTTPStatus.NOT_FOUND)
        body = path.read_bytes()
        self.send_response(HTTPStatus.OK)
        self.send_header("Content-Type", STATIC_TYPES.get(path.suffix, "application/octet-stream"))
        self.send_header("Content-Length", str(len(body)))
        self.send_header("Cache-Control", "no-store")
        if download:
            self.send_header("Content-Disposition", f'attachment; filename="{path.name}"')
        self.end_headers()
        self.wfile.write(body)

    def _body(self) -> dict:
        length = int(self.headers.get("Content-Length") or 0)
        if not length:
            return {}
        try:
            return json.loads(self.rfile.read(length))
        except ValueError:
            return {}

    @staticmethod
    def _safe(base: Path, rel: str) -> Path | None:
        target = (base / unquote(rel)).resolve()
        return target if target.is_relative_to(base.resolve()) else None

    # -- routes ------------------------------------------------------------- #
    def do_GET(self):
        url = urlparse(self.path)
        path = url.path

        if path in ("/", "/index.html"):
            return self._file(WEB_DIR / "index.html")
        if path.startswith("/static/"):
            target = self._safe(WEB_DIR, path.removeprefix("/static/"))
            return self._file(target) if target else self._json({}, HTTPStatus.NOT_FOUND)
        if path.startswith("/outputs/"):
            target = self._safe(OUTPUT_DIR, path.removeprefix("/outputs/"))
            download = "download=1" in (url.query or "")
            return self._file(target, download) if target else self._json({}, HTTPStatus.NOT_FOUND)
        if path == "/api/config":
            return self._json(config_payload())
        if path == "/api/sessions":
            return self._json(sessions_payload())
        if path == "/api/active":
            run = ACTIVE_LIVE
            return self._json({"run_id": run.id if run else None})
        if path.startswith("/api/runs/") and path.endswith("/stream"):
            run = RUNS.get(path.split("/")[3])
            if not run:
                return self._json({"error": "unknown run"}, HTTPStatus.NOT_FOUND)
            return self._stream(run)
        return self._json({"error": "not found"}, HTTPStatus.NOT_FOUND)

    def do_POST(self):
        global ACTIVE_LIVE
        path = urlparse(self.path).path
        body = self._body()

        if path == "/api/run":
            cfg = config_payload()
            if not cfg["ready"]:
                return self._json({"error": f"Missing: {', '.join(cfg['missing'])}"}, HTTPStatus.CONFLICT)
            with RUNS_LOCK:
                if ACTIVE_LIVE is not None:
                    return self._json(
                        {"error": "A deal is already running", "run_id": ACTIVE_LIVE.id},
                        HTTPStatus.CONFLICT,
                    )
            rfp = body.get("rfp")
            rfp = rfp if isinstance(rfp, str) and rfp.strip() else None
            run = start_run("live", live_worker, rfp)
            with RUNS_LOCK:
                ACTIVE_LIVE = run
            return self._json({"run_id": run.id})

        if path == "/api/replay":
            session_id = str(body.get("session_id") or "").strip()
            if not session_id.startswith("sesn_"):
                return self._json({"error": "session_id must start with sesn_"}, HTTPStatus.BAD_REQUEST)
            speed = min(max(float(body.get("speed") or 8), 1), 60)
            run = start_run("replay", replay_worker, session_id, speed)
            return self._json({"run_id": run.id})

        return self._json({"error": "not found"}, HTTPStatus.NOT_FOUND)

    def _stream(self, run: Run):
        self.send_response(HTTPStatus.OK)
        self.send_header("Content-Type", "text/event-stream")
        self.send_header("Cache-Control", "no-cache")
        self.send_header("Connection", "keep-alive")
        self.end_headers()
        # Resume after a reconnect instead of replaying the whole buffer.
        last_id = self.headers.get("Last-Event-ID")
        index = int(last_id) + 1 if last_id and last_id.isdigit() else 0
        try:
            while True:
                with run.cond:
                    while index >= len(run.events) and not run.done:
                        if not run.cond.wait(timeout=15):
                            break
                    pending = run.events[index:]
                    finished = run.done and index + len(pending) >= len(run.events)
                if not pending and not finished:
                    self.wfile.write(b": keep-alive\n\n")  # heartbeat
                for event in pending:
                    self.wfile.write(f"id: {event['seq']}\ndata: {json.dumps(event)}\n\n".encode())
                index += len(pending)
                self.wfile.flush()
                if finished:
                    return
        except (BrokenPipeError, ConnectionResetError):
            return


def main() -> None:
    load_dotenv(ROOT / ".env", override=True)
    host = os.environ.get("HOST", "127.0.0.1")
    port = int(os.environ.get("PORT", "8000"))
    if os.environ.get("ANTHROPIC_BASE_URL"):
        print(f"WARNING: ANTHROPIC_BASE_URL is set ({os.environ['ANTHROPIC_BASE_URL']}). "
              "Managed Agents calls will go there, not to the Anthropic API.")
    server = ThreadingHTTPServer((host, port), Handler)
    server.daemon_threads = True
    print(f"Deal Desk UI running at http://{host}:{port}  (Ctrl+C to stop)")
    try:
        server.serve_forever()
    except KeyboardInterrupt:
        print("\nStopping.")


if __name__ == "__main__":
    main()
