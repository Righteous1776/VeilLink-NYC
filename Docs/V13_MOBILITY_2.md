# V13 batch 03A — Mobility 2.0
Source increment; CI and physical acceptance separate.
- Apple GameController extended-gamepad polling at 30 Hz: left stick movement/steering, right trigger throttle/lift, left trigger brake/lower, right stick horizontal camera. Touch takes precedence; neutral re-arm after touch, mode, gear and lifecycle changes, disconnect/replacement. No custom Bluetooth protocol or specific controller hardware claim.
- Sedan D/R selector with stopped UI guard; C++ separate gas/brake, explicit gear, coasting drag and speed-sensitive steering. Brake approaches zero, direction change decelerates first. Existing fixed-step swept collision and legacy C ABI retained. Gear resets to D on accepted mode change or restore; not checkpointed.
- Native and Swift harness tests cover controller arming, touch precedence, gear guard, acceleration, coasting and brake-to-zero. Original assets and six modes retained.
- Remaining: physical controller and multi-touch acceptance, cockpit geometry, suspension/tire forces, persistent bike/motor/heli, richer haptics. No IPA or version bump; UI-smoke blocker tracked separately.
