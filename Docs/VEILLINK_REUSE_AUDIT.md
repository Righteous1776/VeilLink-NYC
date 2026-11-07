# VeilLink transport reuse audit — initial read-only inventory

Read from `Righteous1776/VeilLink` default branch, without modifying its files.

| Native source | Function | Caution |
|---|---|---|
| `VeilLink/Transport/BLETransport.swift` | CoreBluetooth transport, prioritized packet queues | Imports AVFoundation/Combine; not standalone |
| `VeilLink/Transport/BLEFramer.swift` | Versioned BLE fragmentation/reassembly | Frame overhead, MTU and retransmission need separate tests |
| `VeilLink/Transport/LANTransport.swift` | Network.framework LAN transport, queued frames | Includes Wire Protocol v4 behavior; do not change framing silently |
| `VeilLink/Security/CryptoEngine.swift` | CryptoKit Curve25519, HKDF and ChaChaPoly, authenticated header | Must retain v4 AAD, transcript, replay checks |
| `VeilLink/Security/SessionCoordinator.swift` | Authenticated sessions, routing, identity and replay | Depends on many VeilLink app types; no direct copy |
| `VeilLink/Security/ReplayWindow.swift` | Native replay protection | Need review alongside session coordinator |

## Integration design

The NYC package currently defines a **game-schema boundary only**, not new encryption. This is deliberate: a secure adapter can later wrap the existing authenticated v4 session without creating a second incompatible protocol.

- Native transport decides authenticated peer ID, link priority, and session keys.
- GameSync validates finite coordinates, packet length, monotonic sequences and peer counts.
- Scene updates and remote avatars belong in game code; they must never see raw secret key material.
- Keep BLE and LAN transport separate from the renderer and retain existing VeilLink compatibility tests.
- The VeilLink repository remains read-only unless Owner authorizes a governed integration change.

No claims of working BLE/LAN gameplay, secure pairing, or two-device tests yet.
