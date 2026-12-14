# V15 pickup Metal review

Simulator-only diagnostic using pinned intact pack artifact 16715088560, run 49208782548. The existing native renderer receives unchanged full-resolution texture blocks, 18,175 triangles and four independent wheel nodes. Two camera angles × three steering states produce six actual color/depth/shadow renders; inspect finite half-float pixels, coverage, color variation, exact triangle count and visible steering response. The screenshot grid is tone-mapped display evidence, not a world gameplay scene. No production family admission, resource budget increase, save format change, or IPA. Simulator logical accounting is not physical-device residency evidence; subjective body/arch/wheel quality still requires review.

## CI preflight correction

Run 49209202967 failed before Xcode because an unrelated parking-bundle validator remained in the copied workflow; the test selector also did not match the actual method. The corrected workflow validates the exact ten-file payload and receipt, all six full mip chains, hashes, derived source binding and exact file membership before Xcode, then checks the selector and simulator diagnostic contract. The six Metal views have not yet run. No production admission.

## Shared allocation authority diagnostic

The simulator now uses an isolated instance of the existing V12ResourceAuthority, with live OS headroom for load and per-frame reservations. The portable budget accounts for verified input payload, full resident renderer, largest simultaneous logical and aligned GPU mip upload buffers, retained CPU geometry/index and four offscreen targets. Expected load reservation: 44,199,537 B; transient upload scratch: 8,388,608 B; one frame: 1,572,864 B. The six real draws use tracked resource leases released only after completion (or before submission on error), and the test checks no outstanding allocations, leases or retired resources, with exact renderer resource census. This is conservative logical accounting, not RSS or physical GPU heap measurement. No production ledger entry or road-family mask changes.

## Common intact candidate reader

The initial six-view simulator test 49209508688 passed (artifact 16716552454); the sampled conservative wheel clearance audit 49210956473 reported zero retained body faces inside all 20 envelopes. These are not subjective visual review or a continuous sweep. Shared resource-model CI 49210440604 passed; the newer full-app Metal run 49210440649 was blocked by a Batch 03 SwiftUI type-check error, since addressed in f0634b2 pending full validation. Extract the same exact reader for the portable harness and simulator; reserve 44,199,537 B before parsing or loading. Reject extra files, malformed or false admission receipt, corrupt geometry, symlink roots and incomplete mips. The reader remains review-only; no production bundle or road mask changes.
