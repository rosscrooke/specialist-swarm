"""Idempotent provisioning of the Pigeon environment, skills and agents."""

from __future__ import annotations

import hashlib
import json
from dataclasses import asdict, dataclass, field
from pathlib import Path
from typing import Any

import anthropic
from anthropic.lib import files_from_dir

from pigeon.agents.definitions import (
    SPECIALISTS,
    build_coordinator_params,
    build_specialist_params,
)
from pigeon.config import Settings

SKILL_KEYS = ("triage-taxonomy", "priority-rules")


@dataclass
class PigeonIds:
    environment_id: str
    coordinator_id: str
    agents: dict[str, str]
    skills: dict[str, str]
    skill_hashes: dict[str, str] = field(default_factory=dict)

    @classmethod
    def load(cls, path: Path) -> PigeonIds | None:
        path = Path(path)
        if not path.exists():
            return None
        return cls(**json.loads(path.read_text()))

    def save(self, path: Path) -> None:
        Path(path).write_text(json.dumps(asdict(self), indent=2))


def skill_hash(skill_dir: Path) -> str:
    """sha256 over a skill directory's files: sorted relative paths plus contents."""
    root = Path(skill_dir)
    h = hashlib.sha256()
    for f in sorted(p for p in root.rglob("*") if p.is_file()):
        h.update(f.relative_to(root).as_posix().encode() + b"\0")
        h.update(f.read_bytes() + b"\0")
    return h.hexdigest()


def _upload_skills(
    client: Any, skills_dir: Path, known: dict[str, str], known_hashes: dict[str, str]
) -> tuple[dict[str, str], dict[str, str]]:
    """Create missing skills; upload a new version of any reused skill whose files changed."""
    ids, hashes = dict(known), dict(known_hashes)
    existing = {s.display_name: s.id for s in client.skills.list(source="custom")}
    for key in SKILL_KEYS:
        skill_dir = Path(skills_dir) / key
        digest = skill_hash(skill_dir)
        if key not in ids and key in existing:
            ids[key] = existing[key]
        if key not in ids:
            ids[key] = client.skills.create(display_name=key, files=files_from_dir(skill_dir)).id
        elif hashes.get(key) != digest:
            client.skills.versions.create(ids[key], files=files_from_dir(skill_dir))
        hashes[key] = digest
    return ids, hashes


def provision(client: Any, settings: Settings, skills_dir: Path) -> PigeonIds:
    """Create whatever is missing, reusing IDs saved in settings.ids_path."""
    path = settings.ids_path
    prev = PigeonIds.load(path)
    skills, hashes = _upload_skills(
        client, skills_dir, prev.skills if prev else {}, prev.skill_hashes if prev else {}
    )
    state = PigeonIds(
        environment_id=prev.environment_id if prev else "",
        coordinator_id=prev.coordinator_id if prev else "",
        agents=dict(prev.agents) if prev else {},
        skills=skills,
        skill_hashes=hashes,
    )
    state.save(path)

    if not state.environment_id:
        env = client.beta.environments.create(
            name="pigeon-env",
            config={
                "type": "cloud",
                "networking": {
                    "type": "limited",
                    "allow_package_managers": False,
                    "allow_mcp_servers": False,
                },
            },
        )
        state.environment_id = env.id
        state.save(path)

    for key in SPECIALISTS:
        if key not in state.agents:
            agent = client.beta.agents.create(**build_specialist_params(key, skills))
            state.agents[key] = agent.id
            state.save(path)

    if not state.coordinator_id:
        try:
            coordinator = client.beta.agents.create(**build_coordinator_params(state.agents))
        except anthropic.BadRequestError as exc:
            raise RuntimeError(
                "Creating the coordinator failed with a 400: this organization or beta "
                "header does not accept the `multiagent_20261001` type. Pigeon needs it "
                "(standard managed-agents-2026-04-01 header plus org access); it will not "
                f"fall back to the old `coordinator` type. Original error: {exc}"
            ) from exc
        state.coordinator_id = coordinator.id
        state.save(path)
    return state
