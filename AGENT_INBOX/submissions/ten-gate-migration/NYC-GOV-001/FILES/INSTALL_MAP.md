# Target installation map — future authorized integration only
| Target | Function | Important gate |
|---|---|---|
| AGENTS.md | Single A/B/C bridge preserving existing eight NYC rules | Owner approves exact replacement and rollback |
| .agents/skills/zeo-unified-agent-foundation/** | Pinned official V1.5 skill and components | Checksum verified; no arbitrary downloads at runtime |
| governance/CONSTITUTION_SEAL.json | Actual project epoch and constitutional authority | Owner sets, do not infer from plugin version |
| governance/MANDATORY_READ_SET.json and B basic laws | Mandatory common/role learn-first sources | Real Git full-byte readings and ACK |
| governance/GOVERNOR_REGISTRY.json | Trust identity anchored to source-controlled owner approval | Governor self-description is not proof |
| AGENT_INBOX/00..07, GOVERNOR_AUTHORITY.json, ASSET_GRANTS.json | Six-file C proposals, source learning and asset controls | Study and Inbox machine gates |
| AGENT_INBOX/tools/study_gate.py and inbox_gate.py | Exact original C validators | Actual CLI exit codes |
| AGENT_EXCHANGE/messages/ and receipts/ | Separate immutable B communication channel | Only authorized Relay writes; readback |
| agent_sessions/<TASK-ID>/{SESSION_STATE.json,HANDOFF.md} | Persistent work and idempotency recovery | No missing/uncertain-mutation retry |
| local/private memory M00-M09 | V1.5 memory with M07 pending review | No secrets and no implicit scheduled job |
| .github/workflows/* and GitHub rulesets | Executable CI and branch protection | Owner-reviewed changes; server-side config |

Note: `main` currently has no governance/ or AGENT_INBOX/ sources. Official installer will reject AGENTS collision. None of the above target files is active from this proposal.
