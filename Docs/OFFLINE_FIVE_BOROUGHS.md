# Five Boroughs — source-controlled offline game world

## Existing 5 local areas
The original scene has an accurate Manhattan street and block core plus the 4 outer boroughs, which are generated procedurally at game runtime from locally stored data. No claim is made that all five boroughs are independent, equally detailed 3D mesh packs.

| Area | Source | Coverage |
|---|---|---|
| Manhattan | GEO.manhattan, GEO.upperManhattan, city-grid, blocks, streets, landmarks | Detailed mid/lower Manhattan; north/upper portions are more procedural |
| Brooklyn | GEO.boroughs.brooklyn + boroughs.js | Polygon landmass + generated buildings, neighborhoods and lights |
| Queens | GEO.boroughs.queens + boroughs.js | Polygon landmass + generated buildings, neighborhoods and lights |
| The Bronx | GEO.boroughs.bronx + boroughs.js | Polygon landmass + generated buildings, neighborhoods and lights |
| Staten Island | GEO.boroughs.statenIsland + boroughs.js | Polygon landmass + generated suburban features |

## Actual pinned assets committed in the repository
- \`Assets/City/index.html\`: HTML+Three.js WebGPU/TSL+all original procedural NYC scene modules **fully embedded**. No JS CDN loading after installation. iOS XcodeGen uses this directory as a folder reference; the app's WKWebView loads \`City/index.html\` from its own bundle.
- \`Assets/City/manifest.json\`: reproducible SHA-256/regions/bundle information. Does not assert iPhone GPU verification or completed multiplayer.
- \`Assets/NYC/Boroughs/{manhattan,brooklyn,queens,bronx,staten-island}.json\`: five geographic polygon reference packs extracted from already present \`Engine/Scene/js/nyc-geodata.js\`. Data is physically included in Git and can support future region selection, world versioning and editing. It is **not** extra photogrammetry or models.
- \`Assets/NYC/Boroughs/manifest.json\`: region names, polygon counts, bounds, SHA-256 and original geographic-data SHA-256.
- Full original geographic datasets are also retained under \`Engine/Scene/tools/data/\`. They are source-time inputs, **not** fetched during gameplay.

## Building and pinning
During development, \`npm ci\` may access npm; the installed game never needs npm or jsDelivr.

\`\`\`bash
npm ci
npm run build:offline
npm run pin:offline
npm test
npm run verify:pinned
\`\`\`

The dedicated GitHub Actions workflow runs the above, checks in the generated assets on \`feat/offline-five-borough-world\`, and provides a \`VeilLink-NYC-Five-Borough-Offline\` artifact for download. No manual computer needed.

## Quality, limits and future expansion
No scene/texture/shader downgrade is performed. External Google fonts are replaced by local system-font fallback, because no font files were licensed and bundled.

This does not magically convert outer boroughs to street-level Manhattan detail. Further real GIS or 3D data needs legal source review and separate engineering capacity. A working offline bundle does not establish that iPhone WebGPU is playable or that a signed IPA/multiplayer is ready. Test the real WKWebView and iPhone GPU before claims.
