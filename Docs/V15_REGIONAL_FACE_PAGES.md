# Regional road lossless GPU pages

The four independently verified original road sectors retain their full source page ancestry. A separate producer uses the existing face-constant codec with an explicitly opted-in regional coordinate range. It retains every Float32 position/UV bit, packed normal, RGB, material ID and original triangle order. The producer streams one page at a time into a single random-access payload per sector; original source assets are not changed. Independent verification expands index words without the producer decoder and checks all three original byte streams, world geometry identity, per-page spans and candidate contact-family census.

The output is a visual resource candidate, not a physics installation, regional traversal certificate, or permission to activate the world. Runtime assembly and native/device tests remain separate. No IPA, no quality reduction. Real resource counts and savings require successful CI.

## Native render adapter

The native reader validates the compact producer and independent verification pins, original road manifest page hashes, exact material descriptors, and terrain identity. Each packed page is bounded, decoded with checked references, expanded and hashed against the original streams, then passed to the existing road geometry validator. The Metal staging adapter uploads the exact four existing face-constant buffers, charges a conservative whole-cell GPU allocation and decode workspace, and returns a visual-only receipt. Neither the reader nor the adapter creates native contact authority. Portable tests use a synthetic fixture and exercise all 2304 coordinate identities. Actual Metal frame and integrated traversal remain unqualified.
