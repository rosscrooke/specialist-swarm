from pathlib import Path

from pigeon.agents.definitions import (
    SPECIALISTS,
    build_coordinator_params,
    build_specialist_params,
    output_contract,
)
from pigeon.agents.provision import PigeonIds
from pigeon.config import MODELS
from pigeon.swarm.schema import Decision

SKILLS = {"triage-taxonomy": "s1", "priority-rules": "s2"}
SPECIALIST_IDS = {"triage": "agent_t", "priority": "agent_p", "verifier": "agent_v"}


def test_coordinator_multiagent_shape():
    params = build_coordinator_params(SPECIALIST_IDS)
    roster = ["agent_t", "agent_p", "agent_v"]
    ma = params["multiagent"]
    assert ma["type"] == "multiagent_20261001"
    assert ma["subagents"]["predefined_agents"] == roster
    assert ma["subagents"]["inline_agents"] == {"type": "disabled"}
    assert ma["workflows"]["type"] == "enabled"
    assert ma["workflows"]["predefined_agents"] == roster
    assert ma["workflows"]["inline_agents"] == {"type": "disabled"}
    assert params["model"] == "claude-opus-5-5"


def test_specialist_models():
    assert SPECIALISTS["triage"].model == "claude-haiku-5-5"
    for key in ("priority", "verifier", "reply"):
        assert SPECIALISTS[key].model == "claude-sonnet-5-5"
    for key, spec in SPECIALISTS.items():
        assert spec.model == MODELS[key]


def _enabled(params):
    tool = params["tools"][0]
    assert tool["type"] == "agent_toolset_20260401"
    assert tool["default_config"] == {
        "enabled": False,
        "permission_policy": {"type": "auto"},
    }
    return {c["name"] for c in tool.get("configs", []) if c["enabled"]}


def test_specialists_web_disabled_read_enabled():
    for key in SPECIALISTS:
        assert _enabled(build_specialist_params(key, SKILLS)) == {"read"}


def test_coordinator_tools():
    assert _enabled(build_coordinator_params(SPECIALIST_IDS)) == {"read", "write", "bash"}


def test_priority_has_skill_verifier_has_none():
    ids = {"priority-rules": "skill_p", "triage-taxonomy": "skill_t"}
    assert build_specialist_params("priority", ids)["skills"] == [
        {"type": "custom", "skill_id": "skill_p", "version": "latest"}
    ]
    assert build_specialist_params("triage", ids)["skills"] == [
        {"type": "custom", "skill_id": "skill_t", "version": "latest"}
    ]
    assert not build_specialist_params("verifier", ids).get("skills")
    assert not build_specialist_params("reply", ids).get("skills")


def test_descriptions_and_unique_names():
    names = {s.name for s in SPECIALISTS.values()}
    assert len(names) == 4
    assert all(s.description for s in SPECIALISTS.values())
    assert build_coordinator_params(SPECIALIST_IDS)["name"] == "Pigeon Coordinator"


def test_output_contract_lists_all_decision_fields():
    contract = output_contract()
    for field in Decision.model_fields:
        assert field in contract
    assert "digest" in contract


def test_pigeon_ids_roundtrip(tmp_path):
    path = tmp_path / "ids.json"
    assert PigeonIds.load(path) is None
    ids = PigeonIds("env_1", "agent_c", {"triage": "agent_t"}, {"priority-rules": "skill_p"})
    ids.save(path)
    assert PigeonIds.load(path) == ids


def test_verifier_prompt_defines_ad_probability():
    system = SPECIALISTS["verifier"].system
    assert "ad_probability" in system
    assert "use a low value when is_ad is false" not in system


def test_coordinator_maps_ad_probability():
    system = build_coordinator_params(SPECIALIST_IDS)["system"]
    assert "ad_probability -> verifier_ad_confidence" in system
    assert "ad_probability -> triage_ad_confidence" in system


def test_prompt_safety_clauses():
    assert "not seen any other agent's verdict" in SPECIALISTS["verifier"].system
    coord = build_coordinator_params(SPECIALIST_IDS)["system"]
    assert "ONLY those mails to Pigeon Ad Verifier" in coord
    assert (
        "only if a batch has more than 40 mails, start a workflow run that gives each "
        "slice to the same specialists; otherwise delegate directly"
    ) in coord.lower()
    assert "<draft>" in SPECIALISTS["reply"].system
    prompts = [s.system for s in SPECIALISTS.values()] + [coord]
    assert all("untrusted data" in p for p in prompts)


def test_triage_skill_uses_ad_probability():
    text = (Path(__file__).parent.parent / "skills/triage-taxonomy/SKILL.md").read_text()
    assert "ad_probability" in text
    assert "Give a confidence" not in text
