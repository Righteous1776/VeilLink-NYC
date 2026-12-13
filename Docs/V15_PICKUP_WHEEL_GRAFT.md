# V15 pickup donor-wheel adaptation

Owner authorized replacement of the fused pickup's wheels using an existing vehicle's wheels. The original topology run 48962629554 found a single connected 19,618-triangle component at all three weld tolerances; no source-authored four-wheel partition exists.

This offline review path uses the CC0 electric-GT LOD2 source wheel subtrees, exact source digests, original material/UV streams, per-wheel measured radius and the native pickup profile (track 1.82 m, wheelbase 3.46 m, radius 0.42 m). It retains the source pickup body outside conservative cut windows and records original removed triangle ordinals plus boundary face counts. It does not alter either original. The derived indexed geometry is independently validated with the existing draw planner and front-wheel rig.

Cut regions are geometric hypotheses, not semantic tire labels. Review for residual original tires, body holes, front direction and wheel-arch intersections. The candidate is not automatically included in the default road pack; the original pickup's high texture residency also remains to be resolved. No model quality reduction or IPA generation is authorized by this workflow.

## Boundary clipping review candidate

The second recipe subtracts four 24-plane radial regions from the source faces, with barycentric interpolation of original position, normal, UV and tangent streams. Unaffected vertex bytes are preserved. Record fully removed and partially intersected original triangle ordinals and removed area separately. Compare both candidates with the original using the same projection scale and color-coded donor wheels in four offline geometric views. These are untextured painter-order SVG previews, not Metal or device screenshots. The runtime gate remains closed until residual tires, cut-body integrity, steering clearance and measured GPU admission are resolved.
