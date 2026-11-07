# Proposed A/B/C governance adoption for VeilLink NYC

## Rationale
The repo currently has a concise AGENTS.md and a functioning offline-city/iOS CI, but no persistent Task/Session record, dual mandatory-read evidence, immutable message/receipts, six-file proposal machine gate, or enforceable protected-branch policy. Interrupted Work sessions make resumption and idempotency especially important.

## Owner decision requested
Adopt ZeoStudio-TenGate V1.5 A-unified mode, which integrates B (continuity + Agent Exchange) and C (Governor + Agent Inbox) while preserving original NYC-specific protections. Because existing AGENTS.md collides with the unified installer, use a **reviewed staged migration**. Never overwrite existing files automatically; use Owner-approved single bridge AGENTS.md.

## Roles
Repository Owner -> verified NYC Integration Governor -> Lane Agent. Default Lane INBOX_ONLY. A Governor identity record is not a grant until approved and independently authenticated. Live grants are time-limited and scoped; protected areas still require baseline, lock/lease, CI and Owner review.

## Separation
- AGENT_INBOX: isolated six-file proposals, STUDY_RECORD, Draft PR and Governor decision. DROPPED != ACCEPTED != APPLIED != VERIFIED != RELEASED.
- AGENT_EXCHANGE: authorized Relay-delivered messages, immutable JSON and real READ/RESPONDED receipts. An Exchange message cannot approve a proposal.
- agent_sessions: Task-ID continuity, Git HEAD/baseline, inflight mutation readback, next atomic action; no invented persisted memory.
- memory M00-M09: local/private reviewed memory, with M07 candidate only; never automatically constitutive or a Git write grant.

## NYC mandatory protections
Engine/Scene model geometry, city density, full fidelity, shaders and postprocess cannot be reduced without Owner decision. Runtime offline is mandatory. Maintain prior 113 tests, bundling, Swift Package tests and iOS simulation. Source Righteous1776/VeilLink Wire Protocol v4, CryptoKit, identity, sessions and keys are independently governed: no silent cross-repo copy/mutation, no secrets in JS.

## Migration sequence
1. Review current SHA and policies, obtain Owner-approved governance architecture and appointed Governor.
2. Official V1.5 installer dry-run in **fresh disposable staging**; do not run on active NYC directory because AGENTS.md exists.
3. Compare generated files against NYC constraints; stage full verified A/B/C files plus one combined AGENTS in separate integration branch.
4. Owner approves Epoch Seal and registrar; until then STATUS=DRAFT, not ACTIVE.
5. Establish default-branch trusted baseline and full eleven C sources plus B mandatory-read sources; run both actual machine gates and negative tests.
6. Authorize Relay and test real Exchange receipts, test crash resume, conflict and duplicate-write detection.
7. Run game CI & platform branch protection, then gated PR -> main. New governance becomes effective only after authorized merge/readback.

## Source/version and continuity notes
The installed governance **Skill A/B/C v1.5.0** is a different distribution from the public **ZeoStudio TenGate Python runtime v5.0.0**. The audit pins the latter at `8e089a6f495fa45551cb618e0edaddf93a6f7429`; it is optional and cannot replace A/B/C's dual learning gate. See `FILES/TENGATE_SOURCE_AND_VERSION_BOUNDARY.md`.

If an Agent is interrupted, resume from `FILES/CONTINUITY_HANDOFF.md`, PR #3 and actual remote SHA; do not rebuild or duplicate mutations.

## Required approval
See FILES/OWNER_DECISION_AND_GATES.md. This submission deliberately DOES NOT install a new constitution.
