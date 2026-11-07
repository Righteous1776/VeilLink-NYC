# Native Glass HUD — Independent VeilLink NYC IPA

**Source of truth:** This game is an independent **SwiftUI iOS/iPadOS application (min iOS 15.0)**. The existing WebGPU/WebGL2 Three.js HTML is an **offline asset used as a 3D rendering engine inside the native WKWebView**, not a second online web product.

## Four corner layout

| Placement | UI | Input ownership |
|---|---|---|
| Top-left | The existing real-time, animated NYC minimap, moved from bottom-left; tap to open full atlas | Offline Canvas2D, existing `NYCMapSystem` |
| Top-right | Native glass buttons for Map, Camera and modes/settings | SwiftUI `Menu` and `Button` |
| Bottom-left | A compact **steering-only** wheel, with continuous left/right values | SwiftUI `SteeringPad` |
| Bottom-right | Separate press-and-hold gas and brake pedals, plus boost, jump, ascend/descend or horn by mode | SwiftUI `HoldGlassButton` |
| Remaining 3D viewport | Freely drag anywhere outside buttons to orbit; two fingers pinch to zoom | Existing Three.js `CameraSystem` |

### Actual native implementation
- `Apps/NYC-iOS/NYCGameScreen.swift` owns the full-screen SwiftUI `ZStack`, HUD glass surfaces, transparent safe-area layout and gesture controls.
- `Apps/NYC-iOS/NYCGameBridge.swift` serializes *only local input commands* and receives `nyc.ready`, `nyc.mode`, `nyc.map`. No cryptographic secrets, peer IDs or VeilLink transport are ever passed to the scene.
- `Engine/Scene/js/native-game-contract.js` bridges the native shell to existing movement, vehicle physics, camera and map systems. It refuses unknown actions, non-finite values, or controls while the fullscreen map is open.
- `Runtime/mobile.css` hides duplicate HTML controls **only when the native iOS shell explicitly opts in** and relocates the existing live minimap to top-left, with partial transparency. Standalone web render tests retain the old UI.
- Existing four modes preserved: walking, taxi/car, bicycle, helicopter. No city geometry, texture, light or shader simplifications.

### Touch semantics
The left steering control **does not move the player forward**. Right-side pedals send `forward` and `backward` to the already existing controllers. They can be held simultaneously with steering. Jump/sprint/aircraft altitude use independent hold states; horn, map and camera are taps. `releaseAll` clears persistent controls when the app resigns active, opens the map, or switches modes. Individual press-and-hold controls release on gesture end or disappearance.

### Rendering and size
All image and icon shapes use local SF Symbols / native SwiftUI. No third-party UI library or network font is required. Geometry and existing offline city are retained; the five borough data packs remain in the IPA assets. iOS 15/16 use the WebGL2 backend when the WebGPU device is unavailable.

### Gates and limits
- Node unit tests exercise the real JS native command protocol.
- CI must regenerate `Assets/City/index.html` from the changed scene source and then hash-verify the bundle.
- macOS Xcode build must compile the SwiftUI HUD and run original source/scene tests.
- **Not yet proven:** complete gameplay rendering on iOS 15 hardware, performance, native multitouch on two physical devices, signed IPA or VeilLink multiplayer. Don't label simulator compile as device verification.

## Input safety gate (iOS 15 onwards)
- Both pedals held: **brake takes priority**; releasing brake resumes an already-held throttle. Native transport state does not modify keyboard/gamepad physics.
- SwiftUI hold buttons receive an input-generation reset after map opening, app resign/return and mode switches, preventing a missing touch-ended event from leaving the button visually held.
- The embedded game clears inputs on `visibilitychange`/pagehide and rejects new motion when the document is hidden.
- The SwiftUI controls remain disabled until the city scene reports a **completed first GPU frame**. WebGL2 uses a resolved frame promise when a WebGPU submission queue is absent.
- Tests cover pedal arbitration, hidden-tab reset, dedicated left steering and loading handshake order.
