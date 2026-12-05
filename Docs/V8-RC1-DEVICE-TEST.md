# Native Integration RC1 — physical-device test protocol

**Status:** experimental, not a release. CI's unsigned arm64 IPA requires authorized device signing. Both simulator and device binaries use the optimized NativeRC configuration, but differ in SDK and architecture. Passing automated acceptance is not proof of the latter running on physical hardware.

## Obtain the exact build
- Open the V8 Native Core Actions run for the desired commit.
- Download `NYC-V8-RC1-UNSIGNED-arm64` only if its job passed.
- Retain build-manifest.json; compare the IPA SHA-256 before signing. Signing changes the package hash.
- The separate automated acceptance artifact indicates that a same-source simulator run passed; the RC IPA itself is still unsigned.
- Do not replace the legacy app. The RC has its own bundle ID.

## Device checks (iPhone 13 Pro, iOS 26)
1. Cold launch with network disabled; record visible city geometry and orientation. If stalled or failed, export the black box via the menu.
2. Orbit, move in the loaded city, switch Drive at a clear ground location, accelerate, steer and reverse. Record any collision or missing-road failures; do not assume bridge or borough driving is implemented.
3. Run normally for at least two minutes; export the performance report. Record real visible stutters, thermal changes and UI responsiveness.
4. Background and foreground; test explicit resume and restart. Verify the restored observer position and another visible frame.
5. Send exported JSON, screenshots and build manifest to the project. Do not include device serial numbers or signing secrets.

## Do not certify until verified
- No blank or indefinitely loading screen.
- No unexplained renderer or resource failure.
- Correct offline geometry, controls and recovery.
- Measure A15 performance rather than extrapolate from simulator data.
- Full visual parity, vegetation, borough driving physics, long-duration memory and traffic remain open.
