# TenGate source/version boundary — evidence pinned at audit

## Two distinct implementations; do not confuse version numbers

| Provenance | Verified version | Function | Integration intent |
|---|---|---|---|
| Installed ChatGPT Skill `zeostudio-abc-foundation/zeo-unified-agent-foundation` | Skill metadata `1.5.0` | A unified governance entry with B Task/Session + Agent Exchange and C Governor + six-file Inbox gate; memory M00–M09 | **Primary policy contract for this proposal** |
| Public `Righteous1776/ZeoStudio-TenGate` (`main`) | `pyproject.toml` package `zeostudio-tengate-v5==5.0.0` | Python governance runtime: persistent store, GitHub webhook inbox and HMAC verification, lease/recovery, queue/worker, backups | **Optional runtime adapter only after separate threat-model and Owner review** |

### Audited public upstream
- Repository: https://github.com/Righteous1776/ZeoStudio-TenGate
- SHA on `main` when read: `8e089a6f495fa45551cb618e0edaddf93a6f7429`
- `README.md` labels project "ZeoStudio TenGate V5".
- `pyproject.toml`: Python >=3.11, Apache-2.0, standard-library runtime dependencies.
- `examples/tengate.config.json`: `TENGATE_SEAL_KEY`, `TENGATE_GITHUB_WEBHOOK_SECRET`, `TENGATE_BACKUP_MANIFEST_KEY` are ENV **names**, not secret values.
- Public V5 Git tree contains `src/tengate_v5/**`, `tests/**`, `tools/**`; it does NOT expose A v1.5 official `tools/install_unified.py` nor the A/B/C `SKILL.md` layout as files in that repository.

### Recommended architecture
1. **Policy**: A/B/C Skill v1.5 for authority, learning, proposal states, Exchange semantics and Task-ID durability, only after Owner-approved installation in this NYC repo.
2. **Enforcement**: GitHub rulesets + required checks; mere files in Git cannot enforce real actor privileges.
3. **Runtime (optional)**: Separate TenGate V5 Python service bound to the NYC repository by explicit owner/actor mapping, allowed event types and independent secret management. V5 Webhook server is NOT an iPhone game component.
4. **Identity bridge**: Write a versioned adapter `A/B/C Task-ID <-> TenGate V5 task` only after testing schema compatibility, authorization, replay, leases, authentication and rejected messages. No unconditional equivalence of Governor identity fields or receipt status.
5. **Network separation**: Multiplayer/BLE/LAN, game encryption and signed IPA are unrelated to TenGate V5's GitHub webhook server; the latter must never receive game keys or player packets.

### Safety & acceptance
- Do not `pip install` the V5 package to claim the A/B/C Skill has been installed.
- Do not copy A 1.5 installer from the V5 source tree: it is not found in this audited public Git tree.
- Do not launch an externally reachable Webhook or configure production secrets as part of this governance proposal. A separate security approval is mandatory.
- Runtime V5 requires a maintained host and persistent database; it is unnecessary for the initial six-file Inbox and offline game CI.
- Revalidate actual upstream SHAs and release artifacts before future adoption. This note is a **read-only source audit**, not a compatibility certification.
