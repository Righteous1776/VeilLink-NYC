# Expanded second world physical seam audit

Run the previous continuous 6-leg native transfer route on the second expanded revision. Independently enumerate all 199 local seams (144 previous and 55 involving new terrain) using the actual walking-radius probe and bidirectional native steps, missing-cell stops and retirement checks. Report held seams rather than infer arbitrary navigation. No runtime or parking authority, no IPA.

The held-edge cause audit samples all 2,057 points per held edge rather than stopping at the first failed probe. Compare native walk collision against independently evaluated original oriented boxes, and query surveyed ground separately to detect contact gaps masked by collision. Counts are diagnostic only: no collision removal, no change to actor radius, no new admitted edges. A fully supported row blocked by original geometry is not a terrain seam defect. Mixed results need source-boundary review.
