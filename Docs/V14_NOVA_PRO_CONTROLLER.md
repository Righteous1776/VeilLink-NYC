# Nova Pro / Super Nova controller adaptation
Owner withdrew the previous V14 packaging authorization. Run 47769909378 was already failed with packaging skipped; retire its workflow. No IPA dispatch.

Physical target: GameSir Nova Pro (Super Nova), Xbox-layout face buttons per supplied manual/screenshots. iOS Bluetooth uses the system exposed extended profile, often DS4 emulation; no vendor-name dependency. The game sees semantic A/B/X/Y, not firmware label colors. Physical verification remains necessary.

| Control | Gameplay | Map / overlays |
|---|---|---|
| LS | movement/steer/flight planar motion | map pan |
| RS X | yaw/look; helicopter yaw | photo composition |
| RT/LT | analog acceleration/braking; flight climb/descent | neutralized |
| X | sedan D/R when stopped; otherwise reset look | clear route / photo shutter |
| A | walk interaction; orbit enters walk | confirm / pin |
| B | exit powered mode to walk, subject to simulation guards | close |
| Y | first/third person | map recenter |
| D-pad left/right | immediately request next/previous vehicle | menu selection |
| D-pad up | direct orbit mode | previous menu item |
| D-pad down | walk | next menu item |
| LB/RB | horizontal look / helicopter yaw | zoom out/in |
| LS click | candidate photo mode | no action |
| RS click | recenter look | map center / photo recenter |
| + / Menu | quick settings | close |
| - / Options | map | close |

Quick controller menu: resume, photo (candidate only), sound, haptics, time/weather, map. Advanced controller settings and map landmark browsing are available (see below); custom performance sub-controls, mission lists and destructive/export actions remain touch-driven. Home, capture, M, trigger stops, lighting and back paddles are firmware/OS owned unless mapped to exposed standard controls. Right-stick vertical camera pitch is supported by the V14 camera rig (see below). Use L4/R4 single-button firmware mapping if desired, no assumed distinct paddle events. No custom firmware or HID bypass.

60 Hz main-runloop sampling, edge latch, neutral re-arm, stable controller identity, touch precedence and modal analog release. The motion engine retains physical/transition guards. Test source-level routing and actual native movement; hardware analog travel, Bluetooth, rumble and physical face-label mapping still require device QA.

## Physical diagnostics and verification
Use +/Menu, select Controller diagnostics in the quick menu, press A. Raw LS/RS X/Y and LT/RT values plus all 14 exposed standard button flags are shown. Actual values are clamped and finite, diagnostics cannot drive the vehicle. All analog contexts rearm only after sticks and triggers return to neutral; map uses RS Y for continuous zoom. Test with Nova Pro in its official iOS Bluetooth profile, then verify physical Xbox-layout positions and paddle mappings. For gear: stop, press X once, release RT/LT, then squeeze RT. Hold X to check it does not retrigger. Disconnect while holding RT, reconnect while holding it, verify no unexpected movement. Verify A/B/X/Y, both shoulders, d-pad, +/−, both stick clicks, analog full travel, independent two-wheel and flight controls. Check hardware haptics only when GCController exposes a supported actuator. Apple SDK no-IPA build is independent of these physical checks.

## Vertical camera
Both RS axes now act on the view (helicopter RS X remains yaw control). RS Y adjusts presentation pitch in every mobility mode and in photo mode, without changing collision or player physics. CPU frustum, transparent steam sorting, tree visibility cache, shared Metal camera target, and interior view use the same bounded projection. Existing 16-byte mode ABI keeps legacy-material flag separated by 0.5; zero pitch preserves original camera. R3 resets vertical pitch, transitions/restore start neutral. Pitch is presentation-only and deliberately not persisted in checkpoint schema. Source regression covers range, finite basis, legacy selection and input independence. Actual elevated-view GPU/visual checks remain separate.

## Optional motion camera and navigation
The default-off gyro feature uses only the public GCMotion capability and rotation rate. Enable from the quick menu; a still calibration phase, finite checks, bounded angular rate and smoothing precede presentation-only camera motion. Sensors requiring manual activation are disabled on modal/lifecycle transitions and controller replacement. Nova Pro DS4 firmware may or may not expose rotation rate; diagnostics state this explicitly, and gyro never steers the helicopter or changes vehicle physics. Camera sensitivity cycles 0.6/1.0/1.4 and vertical inversion persists. D-pad left/right browses actual atlas landmarks, A pins the center; crosshair shows center. Actual axis orientation, sensor response and physical motor response require device verification. Apple API reference: https://developer.apple.com/documentation/gamecontroller/gcmotion ; official pairing: https://gamesir.com/pages/tutorial-how-to-connect-super-nova .

## Expanded controller settings and actuator diagnostic
The quick menu contains 20 rows. Direction pad moves selection, A activates/cycles, and LB/RB decrement/increment language, paint vehicle/color, audio volumes, performance profile and cache profile. The focused row scrolls into view. B closes the overlay; gameplay remains neutralized. Volume adjustments are bounded to 0–100% in 10-point increments; profile changes reuse existing settings and do not alter default render quality. Music and diagnostics also have controller actions. Custom FPS, admissions, cache expansion, render-scale and shadow sub-options, restart/export, and mission selection are still touch-only.

Controller vibration test uses the active input owner's exposed default actuator, a single bounded transient, and a separate diagnostic player. It does not fall back to device haptics. A submitted pulse is not physical proof; user must confirm motor response. Unsupported locality or API error produces a diagnostic result. Disconnect, controller replacement, overlay close and view retirement stop the diagnostic player. No firmware access, IPA dispatch or physical-device validation is implied.

## Last-input adaptive interface (V14)
Connection alone does not enable controller presentation. Once a neutral sample has been observed, intentional button/stick/trigger activity selects the controller HUD. The touchscreen selects touch HUD again; ongoing touch blocks controller reclaim, and disconnect/identity change clears presentation and requires rearming. Virtual stick/pedals and flight yaw touch buttons are hidden in controller presentation. Current mode and requested mode selection remain distinct, and all six mobility modes are reachable through direct vehicle cycling plus dedicated up/down shortcuts. Existing physics guards remain authoritative. Top toolbar, interior prompts, map and settings show controller labels; map up/down selects mission actions and A activates; left/right browse landmarks, LS pans and leaves mission selection. Settings has 32 controller rows, including custom profile sub-controls (only effective in Custom), cache trim, runtime preference, restart (two confirmations), QA capture/export, and black-box export. Photo Y requests the system export picker. iOS-owned file picker, OS dialogs, firmware buttons, and any non-native legacy WebView flows are outside this in-game coverage; hardware, gesture arbitration and UI layout require simulator/device acceptance. No IPA dispatch.

## One-press vehicle carousel
D-pad left directly requests Sedan → Motorcycle → Bicycle → Helicopter → Sedan. D-pad right reverses that order. Walking and orbit are not carousel slots: down/B requests walking, up requests orbit. From walking/orbit, left requests sedan and right requests helicopter. No confirm button is needed. Active vehicle highlight follows accepted simulation state; pending requests have a spinner, rejected requests an orange outline. A rejected target does not trap the cycle cursor. Pending transitions block another request until resolved, and held buttons do not repeat. Existing transition, indoor and airborne guards remain in force. The left-forward ordering is intentional to match the owner's requested left-key cycling. Native harness includes cycle and edge tests; physical UI/latency acceptance remains separate.

## Console-exclusive visual design
Shared V14ConsoleTheme / V14ConsolePanel / V14ConsoleHint / V14ConsoleFocusRow supply warm gold focus, graphite panels and compact physical-key legends. Gameplay uses an unboxed vertical vehicle rail along the right edge; the bottom-left movement legend is removed. Active is gold, pending spinner, rejected orange. Existing touch HUD remains a separate branch. Settings in controller mode uses six categories, left/right changes category, up/down navigates rows, A activates, shoulders adjust values, B exits. Disabled custom-profile/runtime/restart entries display lock state; selected items scroll into view. Map uses centered reticle and mission focus rows with bottom controller legend; photography replaces touch shutter and exit with key hints and keeps the system export presenter mounted. Time/weather uses consistent focus rows and scroll-follow. These are native SwiftUI source changes, not captured simulator screenshots. No extra render passes or new art assets. Physical layout, focus visibility and input transitions require Apple SDK and real-device acceptance. No IPA dispatch.

## Immersion-first HUD refinement
Owner requested no persistent bottom-left instructions and no common vehicle container. Four individually rendered icons stack vertically at the right edge; only active/pending/rejected entries show their names. A thin status mark and shadow preserve contrast without a background box. Vehicle readout sits below the rail in the same layout, with compact spacing on short landscapes. Top-right label reads 手柄模式 / GAMEPAD. Contextual interior prompts remain only during an interior interaction or notice. Touch HUD is unchanged. Existing one-press cycle and modal controls remain intact. Visual layout and actual occlusion require simulator/device validation.
