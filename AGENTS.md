# Agent entrypoint — VeilLink NYC

Owner authority: project owner. This repository is separate from VeilLink.

1. Always inspect README.md, Docs/STATUS.md, Docs/ARCHITECTURE.md and this file before changes.
2. Never modify VeilLink's main branch. Shared SDK extraction needs explicit review and tests.
3. Use feature branches and PRs. Preserve exact imported world files unless the Owner approves changes.
4. No downscaling city geometry, effects, textures or render resolution without Owner approval.
5. No fake claims: distinguish local source checks, CI builds, simulator builds, signed IPA and on-device gameplay.
6. Multi-agent tasks default to INBOX_ONLY; coordinate integration via Owner / Governor.
7. Native identity, authenticated transport, keys and cryptography remain outside WebView.
8. No remote data requirement at GAME runtime. Downloading dependencies at BUILD time is permitted.
