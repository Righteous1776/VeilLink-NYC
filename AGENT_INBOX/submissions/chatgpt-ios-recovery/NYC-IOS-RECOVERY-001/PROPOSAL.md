# Integrated iOS 15 blank-screen + offline startup source patch

The first installed IPA showed only native HUD over an empty white or black city surface. Its runtime awaits 16 shader-compilation tasks before registering its animation loop; compile exceptions are caught inside console-only logs. PR #10 added startup error UI and some stages, PR #11 separately proposed fail-closed offline loading; both modify NYCWebView.swift and Scripts/build-offline.mjs.

This consolidated **inert** patch resolves those source overlaps, preserves all city code and full-quality settings, inserts offline CSP plus native WKContentRuleList preflight before City/index.html is loaded, routes Retry through the same offline preflight, reports shader precompile completion (about every 5%), reports the first three swallowed compile warnings, and reports post-ready WebGL context loss to native HUD. It records the exact postFX MRT buffer stage separately to identify the iOS 15 point of failure, and wraps temporary scene visibility and render-target cleanup in try/finally.

No geometry, traffic, buildings, SSR/bloom, shadows, camera, native touch mapping, renderer resolution, original 16-way shader compile concurrency or graphics fidelity is reduced. The extra probe canvas from prior PR #10 is retained unchanged in this first integrated proposal; PR #12 recommends reviewing its GPU context pressure in a subsequent evidence-led patch.

This instrumentation does NOT establish the cause of blank screens or prove correct GPU output. Only actual iOS 15 device tests and screen capture can verify parity with the desktop demo. No new compiled City HTML is pinned until authorized integration.

This patch is a single integration alternative to PR #10 and PR #11, NOT approval to stack all three patches or merge any product code.