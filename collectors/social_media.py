"""Social Media Collector: agent definition (owner: Gio / thegiomancer).

Status: first build prototype (beta). Its build style and method are the reference for the
other collectors, which reuse the same methodology with different subjects and intake
parameters; expect changes after the team reviews it.

Minimal and focused on purpose. The coordinator calls this agent; it only collects.
How to collect lives in skills/social-media-collector/SKILL.md, not here.
"""

SPEC = {
    "key": "social_media",
    "name": "Social Media Collector",
    # Team standard for collectors: Haiku 5.5 at medium effort, with reasoning (adaptive thinking).
    # Managed Agents runs thinking by default; effort is pinned explicitly so it doesn't drift.
    "model": {"id": "claude-haiku-5-5", "effort": "medium"},
    "skill_dir": "skills/social-media-collector",
    "output_file": "social_media.json",
    "max_anthropic_items": 2,  # checked by run_collector.py; keeps the focus on AI general news
    "system": (
        "You are the Social Media Collector in an AI news swarm. You gather what the AI "
        "community is discussing, plus Anthropic's own announcements, inside the time window "
        "you are given. Use the social-media-collector skill and follow it exactly: score "
        "every candidate with its weighting and return only the 5 best, with a short summary. "
        "You only collect and report; a coordinator writes the final report. Never report "
        "anything outside the window, and never invent items, dates, links or numbers."
    ),
    # web on: the job reads live public sources. Calls the server can't clear are denied
    # by run_collector.py, because collector runs are unattended.
    "tools": [
        {
            "type": "agent_toolset_20260401",
            "default_config": {"enabled": True, "permission_policy": {"type": "auto"}},
        }
    ],
}
