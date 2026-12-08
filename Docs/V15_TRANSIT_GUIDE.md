# V15 Batch 02 · Offline shuttle guide

Open the bus menu in the native full map. Select a shuttle or the nearest served stop to show its direction and stops. Use the direction button to inspect the return leg. Tap either stop in the card to set a road navigation waypoint. The nearest-stop distance is straight-line distance from the player. Waypoints use the existing player profile storage.

The guide reads the reciprocal service legs and stop offsets from the bundled `actors.index.json`. It reuses the verified road router's sampled Bézier connectors and the existing curb marker projection. Under explicit service, native traffic dwells only at the reciprocal leg endpoints. Intermediate lanes and unused candidate markers are excluded from the guide. Earlier packs with no service table still show their legacy stop markers. Invalid service records leave the road router and stop lookup independently usable.

These are fictional game shuttles. The guide has no MTA data, live ETAs, player boarding or additional simulation actors. The Linux harness checks route direction, active stops, nearest selection, old indexes and malformed data. Simulator and device interaction remain acceptance items.
