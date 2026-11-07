# NYC-GOV-001 — TenGate migration proposal
- agent_id: ten-gate-migration
- task_id: NYC-GOV-001
- base_main_sha: 7f10db9d18e21f54f7165a2d9e8932d73b60d637
- created_at: 2026-11-08
- status: MIGRATION_PLAN_ONLY; LEARNING_BLOCKED; not a validated AGENT-DROP
- scope: Existing governed NYC repo -> ZeoStudio-TenGate A/B/C V1.5
- protected_surfaces: AGENTS.md, governance/**, AGENT_INBOX/**, AGENT_EXCHANGE/**, agent_sessions/**, .github/workflows/**, branch protection, signing, protocols, keys, VeilLink source
- known_overlaps: existing NYC AGENTS.md and independent Righteous1776/VeilLink governance; no other current NYC PR observed
- assets: none

## Observed
main: 7f10db9d18e21f54f7165a2d9e8932d73b60d637; main.protected=false; existing AGENTS.md blob: 346c4626fe69ee55e61f70bf5b4b968d9685288c.
Target has no governance/CONSTITUTION_SEAL.json, governance/MANDATORY_READ_SET.json, AGENT_INBOX/07_LEARNING_GATE.md or AGENT_EXCHANGE. B and C learning cannot complete. No new governor or governance epoch has been approved or installed.

## Work boundary
This PR changes ONLY this submission directory. Proposed files under FILES are inert documentation, not active governance. Do not call it APPLIED, VERIFIED or ACTIVE.
