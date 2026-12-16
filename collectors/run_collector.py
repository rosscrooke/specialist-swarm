"""Provision and test-run ONE collector agent on its own, before the coordinator exists.

Usage (from the repo root, with ANTHROPIC_API_KEY in your shell or in a local .env):
    python collectors/run_collector.py social_media            # since the last successful run
    python collectors/run_collector.py social_media --hours 6  # manual override: last 6 hours

Window: each run covers from the end of the last successful run up to now, so nothing is
missed or repeated. The first run (no history yet) covers the last 24 hours. A failed run
does not move the window forward. When the coordinator exists, it should own this window
and pass the same one to every collector.

What it does, all safe to re-run:
1. Reuses the shared cloud environment in .environment_id (creates it if missing).
2. Uploads the collector's skill folder, or adds a new skill version when the folder changed.
3. Creates the collector agent with the skill attached, or updates it when its spec changed.
   Order matters: the skill is attached before the coordinator will ever pin this agent.
4. Runs one session with the time window, streams it, and saves the output files to
   outputs/<collector>/<timestamp>/.

IDs are kept in .collector_ids.json (git-ignored, per person), which the coordinator reads later.
"""

import argparse
import hashlib
import importlib
import json
import os
import sys
import time
from datetime import datetime, timedelta, timezone
from pathlib import Path

from anthropic import Anthropic
from anthropic.lib import files_from_dir

ROOT = Path(__file__).resolve().parent.parent
STATE = ROOT / ".collector_ids.json"
ENV_ID = ROOT / ".environment_id"


def load_key() -> None:
    if os.environ.get("ANTHROPIC_API_KEY"):
        return
    try:
        from dotenv import load_dotenv
        load_dotenv(ROOT / ".env")
    except ImportError:
        pass
    if not os.environ.get("ANTHROPIC_API_KEY"):
        raise SystemExit("Set ANTHROPIC_API_KEY (shell or a local .env) before running.")


def folder_hash(folder: Path) -> str:
    h = hashlib.sha256()
    for p in sorted(folder.rglob("*")):
        if p.is_file():
            h.update(p.relative_to(folder).as_posix().encode())
            h.update(p.read_bytes())
    return h.hexdigest()[:16]


def spec_hash(spec: dict) -> str:
    keep = {k: spec[k] for k in ("name", "model", "system", "tools")}
    return hashlib.sha256(json.dumps(keep, sort_keys=True).encode()).hexdigest()[:16]


def ensure_environment(client: Anthropic) -> str:
    if ENV_ID.exists():
        return ENV_ID.read_text().strip()
    env = client.beta.environments.create(
        name="specialist-swarm-env",
        config={"type": "cloud", "networking": {"type": "unrestricted"}},
    )
    ENV_ID.write_text(env.id)
    print(f"Environment created: {env.id}")
    return env.id


def ensure_skill(client: Anthropic, spec: dict, state: dict) -> str:
    folder = ROOT / spec["skill_dir"]
    if not (folder / "SKILL.md").exists():
        raise SystemExit(f"No SKILL.md in {folder}")
    digest = folder_hash(folder)
    if state.get("skill_id") and state.get("skill_hash") == digest:
        print(f"Skill unchanged: {state['skill_id']}")
        return state["skill_id"]
    if state.get("skill_id"):
        client.skills.versions.create(skill_id=state["skill_id"], files=files_from_dir(str(folder)))
        print(f"Skill updated (new version): {state['skill_id']}")
    else:
        # Owner suffix keeps titles unique if teammates share one Console workspace.
        owner = os.environ.get("COLLECTOR_OWNER") or os.environ.get("USER") or "team"
        skill = client.skills.create(
            display_name=f"{folder.name} ({owner})",
            files=files_from_dir(str(folder)),
        )
        state["skill_id"] = skill.id
        print(f"Skill uploaded: {skill.id}")
    state["skill_hash"] = digest
    state.pop("agent_spec_hash", None)  # force the agent to re-pin the new skill version
    return state["skill_id"]


def ensure_agent(client: Anthropic, spec: dict, state: dict, skill_id: str):
    fields = dict(
        name=spec["name"],
        model=spec["model"],
        system=spec["system"],
        tools=spec["tools"],
        skills=[{"type": "custom", "skill_id": skill_id, "version": "latest"}],
        metadata={"hackathon": "partner-basecamp-2026", "track": "specialist-swarm",
                  "role": "collector", "collector": spec["key"]},
    )
    digest = spec_hash(spec)
    if state.get("agent_id") and state.get("agent_spec_hash") == digest:
        agent = client.beta.agents.retrieve(state["agent_id"])
        print(f"Agent unchanged: {agent.id} (version {agent.version})")
        return agent
    if state.get("agent_id"):
        current = client.beta.agents.retrieve(state["agent_id"])
        agent = client.beta.agents.update(state["agent_id"], version=current.version, **fields)
        print(f"Agent updated: {agent.id} (version {agent.version})")
    else:
        agent = client.beta.agents.create(**fields)
        print(f"Agent created: {agent.id} (version {agent.version})")
    state["agent_id"] = agent.id
    state["agent_spec_hash"] = digest
    return agent


def iso_z(dt: datetime) -> str:
    return dt.isoformat().replace("+00:00", "Z")


def pick_window(state: dict, hours: float | None) -> tuple[datetime, datetime, str]:
    """Window = since the last successful run; first run (or --hours) = the last N hours."""
    end = datetime.now(timezone.utc).replace(microsecond=0)
    if hours is not None:
        return end - timedelta(hours=hours), end, f"manual: last {hours:g} hours"
    last = state.get("last_window_end")
    if last:
        start = datetime.fromisoformat(last.replace("Z", "+00:00"))
        return start, end, f"since last successful run ({last})"
    return end - timedelta(hours=24), end, "first run: last 24 hours"


def run_session(client: Anthropic, spec: dict, agent, environment_id: str,
                start: datetime, end: datetime) -> Path:
    window = f"WINDOW_START={iso_z(start)}  WINDOW_END={iso_z(end)}"
    session = client.beta.sessions.create(
        agent={"type": "agent", "id": agent.id, "version": agent.version},
        environment_id=environment_id,
        async_tools={"type": "enabled"},
        title=f"{spec['name']} test run {end:%Y-%m-%d %H:%M}Z",
    )
    print(f"\nSession {session.id}\nTrace: https://platform.claude.com/workspaces/default/agents/sessions/{session.id}")
    print(f"Window: {window}\n")
    message = (f"Collect for this window and follow your skill.\n{window}\n"
               f"Write /mnt/session/outputs/{spec['output_file']} and reply with your summary.")
    with client.beta.sessions.events.stream(session_id=session.id) as stream:
        client.beta.sessions.events.send(
            session_id=session.id,
            events=[{"type": "user.message", "content": [{"type": "text", "text": message}]}],
        )
        for event in stream:
            t = event.type
            if t == "agent.message":
                for block in event.content:
                    if getattr(block, "type", None) == "text":
                        print(block.text, end="", flush=True)
            elif t in ("agent.tool_use", "agent.mcp_tool_use"):
                name = getattr(event, "name", "?")
                if getattr(event, "evaluated_permission", None) == "ask":
                    # Unattended run: never approve a paused call blindly.
                    client.beta.sessions.events.send(
                        session_id=session.id,
                        events=[{"type": "user.tool_confirmation", "tool_use_id": event.id, "result": "deny"}],
                    )
                    print(f"\n  [denied paused call: {name}]", flush=True)
                else:
                    print(f"\n  [tool: {name}]", flush=True)
            elif t == "session.status_idle":
                if getattr(getattr(event, "stop_reason", None), "type", None) != "requires_action":
                    print("\n\n[collector finished]")
                    break
            elif t == "session.status_terminated":
                print("\n\n[session terminated]")
                break

    out_dir = ROOT / "outputs" / spec["key"] / f"{end:%Y%m%dT%H%MZ}"
    out_dir.mkdir(parents=True, exist_ok=True)
    for attempt in range(4):  # short indexing lag after idle
        files = [f for f in client.beta.files.list(scope_id=session.id, betas=["managed-agents-2026-04-01"]).data
                 if getattr(f, "downloadable", True)]
        if files:
            break
        time.sleep(2)
    for f in files:
        client.beta.files.download(f.id).write_to_file(str(out_dir / f.filename))
        print(f"saved {out_dir / f.filename}")
    if not files:
        print("No output files found. Check the trace link above.")
    return out_dir


def check_output(spec: dict, out_dir: Path) -> bool:
    path = out_dir / spec["output_file"]
    if not path.exists():
        print(f"CHECK: {spec['output_file']} missing")
        return False
    data = json.loads(path.read_text())
    items = data.get("items", [])
    start = datetime.fromisoformat(data["window"]["start"].replace("Z", "+00:00"))
    problems = []
    if len(items) > 5:
        problems.append(f"{len(items)} items, max is 5")
    max_anthropic = spec.get("max_anthropic_items")
    if max_anthropic is not None:
        n = sum(1 for it in items if it.get("anthropic") or (it.get("score_breakdown") or {}).get("anthropic", 0) > 0)
        if n > max_anthropic:
            problems.append(f"{n} Anthropic items, max is {max_anthropic}")
    for i, it in enumerate(items, 1):
        if not it.get("url"):
            problems.append(f"item {i} has no url")
        when = it.get("published_at")
        if when:
            ts = datetime.fromisoformat(when.replace("Z", "+00:00"))
            if ts.tzinfo is None:
                ts = ts.replace(tzinfo=timezone.utc)
            if it.get("date_precision") == "day":
                if ts.date() < start.date():
                    problems.append(f"item {i} dated {ts.date()} is before the window")
            elif ts < start:
                problems.append(f"item {i} at {when} is before the window")
        else:
            problems.append(f"item {i} has no published_at")
    if not data.get("collector_summary"):
        problems.append("no collector_summary")
    print(f"CHECK: {len(items)} items, {data.get('candidates_considered', '?')} candidates scored")
    print("CHECK: " + ("passed" if not problems else "FAILED: " + "; ".join(problems)))
    return not problems


def main() -> None:
    parser = argparse.ArgumentParser()
    parser.add_argument("collector", help="module name in collectors/, e.g. social_media")
    parser.add_argument("--hours", type=float, default=None,
                        help="override the window: last N hours (default: since the last successful run, "
                             "or 24 hours on the first run)")
    args = parser.parse_args()

    sys.path.insert(0, str(Path(__file__).resolve().parent))
    spec = importlib.import_module(args.collector).SPEC
    load_key()
    client = Anthropic()

    all_state = json.loads(STATE.read_text()) if STATE.exists() else {}
    state = all_state.setdefault(spec["key"], {})
    environment_id = ensure_environment(client)
    skill_id = ensure_skill(client, spec, state)
    agent = ensure_agent(client, spec, state, skill_id)
    STATE.write_text(json.dumps(all_state, indent=2))

    start, end, why = pick_window(state, args.hours)
    print(f"Window ({why}): {iso_z(start)} to {iso_z(end)}")
    out_dir = run_session(client, spec, agent, environment_id, start, end)
    if check_output(spec, out_dir):
        # Only a passing run moves the window forward, so a failed run is retried next time.
        state["last_window_end"] = iso_z(end)
        STATE.write_text(json.dumps(all_state, indent=2))
        print(f"Next run starts from {iso_z(end)}")


if __name__ == "__main__":
    main()
