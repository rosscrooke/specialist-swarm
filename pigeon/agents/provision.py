"""Idempotent provisioning of the Pigeon environment, skills and agents."""

from __future__ import annotations

import json
from dataclasses import asdict, dataclass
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

    @classmethod
    def load(cls, path: Path) -> PigeonIds | None:
        path = Path(path)
        if not path.exists():
            return None
        return cls(**json.loads(path.read_text()))

    def save(self, path: Path) -> None:
        Path(path).write_text(json.dumps(asdict(self), indent=2))


def _upload_skills(client: Any, skills_dir: Path, known: dict[str, str]) -> dict[str, str]:
    ids = dict(known)
    existing = {s.display_name: s.id for s in client.skills.list(source="custom")}
    for key in SKILL_KEYS:
        if key in ids:
            continue
        if key in existing:
            ids[key] = existing[key]
            continue
        skill = client.skills.create(display_name=key, files=files_from_dir(Path(skills_dir) / key))
        ids[key] = skill.id
    return ids


def provision(client: Any, settings: Settings, skills_dir: Path) -> PigeonIds:
    """Create whatever is missing, reusing IDs saved in settings.ids_path."""
    path = settings.ids_path
    prev = PigeonIds.load(path)
    skills = _upload_skills(client, skills_dir, prev.skills if prev else {})
    state = PigeonIds(
        environment_id=prev.environment_id if prev else "",
        coordinator_id=prev.coordinator_id if prev else "",
        agents=dict(prev.agents) if prev else {},
        skills=skills,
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
