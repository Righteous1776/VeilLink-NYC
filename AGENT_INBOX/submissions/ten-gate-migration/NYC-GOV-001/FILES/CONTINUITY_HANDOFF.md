# Durable handoff — NYC-GOV-001 (proposal state only)

**Task-ID:** `NYC-GOV-001`  
**Parent repository:** `Righteous1776/VeilLink-NYC`  
**Protected main baseline observed:** `7f10db9d18e21f54f7165a2d9e8932d73b60d637`  
**Submission:** `AGENT_INBOX/submissions/ten-gate-migration/NYC-GOV-001/`  
**Branch:** `agent-drop/ten-gate-migration/NYC-GOV-001`  
**Review:** Draft PR #3 https://github.com/Righteous1776/VeilLink-NYC/pull/3

## Verified
- Remote PR #3 exists and is a Draft PR against `main`.
- Eleven original changed paths all belonged to this one submission namespace (6 required + 5 inert drafts), no product/governance paths modified.
- `STUDY_RECORD.json` parses and is pinned to a full 40-hex base. Its one observed `AGENTS.md` hash does **not** satisfy the 11-file C reading set.
- Target branch still lacks the C `07_LEARNING_GATE.md` plus B `CONSTITUTION_SEAL.json` and `MANDATORY_READ_SET.json`; no genuine double-gate PASS is possible.
- Main was `protected=false` when checked. This is a server-side enforcement gap.
- Installed A V1.5 Skill and public TenGate V5.0.0 Python runtime are separate distributions; adoption must pin each independently.

## Not verified / not done
- No installed active constitution, NYC epoch or appointed Governor in the target repository.
- No local `install_unified.py` run, no C `study_gate.py` run, no C `inbox_gate.py` run and no B Mandatory-Read ACK.
- No actual Exchange message/receipt pair, full Session persistence test, runtime V5 service or branch ruleset configured.
- This draft does not confer release permission, main write or permission to mutate `Righteous1776/VeilLink`.

## Resume protocol
1. Re-read latest main, PR #3 and this handoff. If the SHA has changed, mark `STALE_BASE_HOLD` until reviewed.
2. Owner decides on A/B/C architecture, NYC governor identity, actual epoch and platform protection.
3. Only after Owner approval, use a **new integration branch** to stage the full verified A 1.5 installer tree and customized AGENTS. Never execute the installer against the existing live repo in overwrite mode.
4. Run dual machine gates and negative tests, then open a separate **integration PR**, verify CI and branch rules, and only then consider merging.
5. Treat TenGate V5.0.0 Python runtime as a separately reviewed optional enhancement; it is not required to satisfy A v1.5 proposal adoption.

**Next atomic action:** authorized Owner/Governor review of the exact staged policy and epoch proposal. Until that happens `MIGRATION_PLAN_ONLY / LEARNING_BLOCKED`.
