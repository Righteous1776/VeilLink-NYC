// Build-only street source transformation, independently tested before full capture.
export function patchNativeStreet(src){
    function replace(a,b){if(src.split(a).length!==2)throw Error('capture anchor changed: '+a);src=src.replace(a,b);}
    replace('function buildStreetDetails(scene) {','function buildStreetDetails(scene, signalAllowed) {');
    replace('  AVENUES,\n  STREETS,','  AVENUES,\n  STREETS,\n  ALL_AVENUES,\n  ALL_STREETS,');
    replace('  const streetLensMatrices = [];','  const streetLensMatrices = [];\n  const aveJunctions=[],streetJunctions=[];');
    replace('  for (let a = 0; a < AVENUES.length; a++) {\n    const ave = AVENUES[a];\n    for (let s = 0; s < STREETS.length; s++) {\n      const st = STREETS[s];',`  const signalAvenues=ALL_AVENUES.filter(a=>!a.isHighway && a.segs?.length);
  const signalStreets=ALL_STREETS.filter(s=>s.runs?.length && !s.isTransverse);
  for (const base of signalAvenues) {
    for (const source of signalStreets) {
      const segment=base.segs.find(v=>source.z>=v.z0-0.1 && source.z<=v.z1+0.1 && v.w>0);
      const run=source.runs.find(v=>base.x>=v[0]-0.1 && base.x<=v[1]+0.1 && v[3]>0);
      if(!segment||!run||!signalAllowed(base.x,source.z))continue;
      const ave={...base,width:segment.w},st={...source,width:run[3]};`);
    replace('          (armDist < 4.0 ? aveLensMatrices : streetLensMatrices).push(dummy.matrix.clone());','          (armDist < 4.0 ? aveLensMatrices : streetLensMatrices).push(dummy.matrix.clone());\n          (armDist < 4.0 ? aveJunctions : streetJunctions).push([ave.x,st.z]);');
    replace('  const detailZMin = streetZ(61);\n  const detailZMax = streetZ(14);','  // Native coverage uses every validated non-park block, not a spawn-area crop.');
    replace('    if (b.cz < detailZMin || b.cz > detailZMax || b.cx < -920 || b.cx > 920) continue;','    // Keep original curb checks for all source blocks.');
    replace('  const placedPoles = [];','  const placedPoles = [];\n  const poleCells=new Map();\n  const poleKey=(x,z)=>Math.floor(x/16)+","+Math.floor(z/16);\n  const rememberPole=p=>{placedPoles.push(p);const k=poleKey(p.x,p.z);if(!poleCells.has(k))poleCells.set(k,[]);poleCells.get(k).push(p);};');
    replace('    for (let i = 0; i < placedPoles.length; i++) {\n      const dx = placedPoles[i].x - x;\n      const dz = placedPoles[i].z - z;\n      if (dx * dx + dz * dz < md2) return false;\n    }',`    const ix=Math.floor(x/16),iz=Math.floor(z/16),range=Math.ceil(minDist/16);
    for(let a=ix-range;a<=ix+range;a++)for(let b=iz-range;b<=iz+range;b++){
      for(const p of poleCells.get(a+","+b)??[]){
        const dx=p.x-x,dz=p.z-z;if(dx*dx+dz*dz<md2)return false;
      }
    }`);
    // Existing placements use exactly four push sites. Do not rewrite helper recursion.
    if((src.match(/placedPoles\.push\(\{ x:/g)??[]).length!==4)throw Error('pole placement anchors');
    src=src.replaceAll('placedPoles.push({ x:','rememberPole({ x:');

    // Native-only shared templates. Preserve instance locations, count and
    // original bounding envelopes so sidewalk clearance is not reduced.
    replace('new THREE.CylinderGeometry(0.22, 0.26, 0.85, 8), hydrantMat',`mergeGeometries([
      new THREE.CylinderGeometry(.145,.17,.56,20).translate(0,-.045,0),
      new THREE.CylinderGeometry(.24,.26,.10,20).translate(0,-.375,0),
      new THREE.CylinderGeometry(.22,.22,.065,20).translate(0,.235,0),
      new THREE.SphereGeometry(.22,20,10,0,Math.PI*2,0,Math.PI/2).scale(1,.72,1).translate(0,.267,0),
      new THREE.CylinderGeometry(.085,.085,.14,12).rotateZ(Math.PI/2).translate(.18,.015,0),
      new THREE.CylinderGeometry(.085,.085,.14,12).rotateZ(Math.PI/2).translate(-.18,.015,0),
      new THREE.CylinderGeometry(.065,.065,.045,6).translate(0,.402,0)
    ]), hydrantMat`);
    // Preserve the original instance matrices; label only the exact source
    // template so an optional native near-detail asset can replace it.
    replace('  group.add(hydrantInst);',`  hydrantInst.name='V14-Curb-Hydrant';group.add(hydrantInst);`);
    replace('new THREE.BoxGeometry(0.65, 1.25, 0.65), uspsMat',`mergeGeometries([
      new THREE.BoxGeometry(.61,.81,.61).translate(0,-.11,0),
      new THREE.CylinderGeometry(.305,.305,.61,24,1,false,0,Math.PI).rotateZ(Math.PI/2).translate(0,.295,0),
      new THREE.BoxGeometry(.65,.065,.65).translate(0,-.592,0),
      new THREE.BoxGeometry(.42,.055,.024).translate(0,.28,.317),
      new THREE.BoxGeometry(.44,.085,.020).translate(0,.19,.317),
      ...[-1,1].flatMap(x=>[-1,1].map(z=>new THREE.BoxGeometry(.09,.14,.09).translate(x*.23,-.52,z*.23)))
    ]), uspsMat`);
    replace('  addMatrixArrayInstanced(unitBox, cartSteelMat, cartBoxMatrices);',`  const nativeCartShell=mergeGeometries([
      new THREE.BoxGeometry(.98,.84,.98).translate(0,-.08,0),
      new THREE.BoxGeometry(1,.065,1).translate(0,.45,0),
      ...[-1,1].flatMap(x=>[-1,1].map(z=>new THREE.BoxGeometry(.045,.89,.045).translate(x*.477,0,z*.477))),
      ...[-.28,0,.28].map(z=>new THREE.BoxGeometry(.025,.12,.20).translate(.488,.30,z)),
      new THREE.BoxGeometry(.035,.045,.78).translate(-.482,.25,0)
    ]);
    addMatrixArrayInstanced(nativeCartShell, cartSteelMat, cartBoxMatrices);`);
    replace('  const treeField = createTreeField(scene, treePositions);','  scene.add(group); return {group,footprints,nativeTrees:treePositions,nativeSteam:Array.from({length:totalSteamSprites},(_,i)=>[...smokeOriginArr.slice(i*3,i*3+3),0,...smokeWindArr.slice(i*3,i*3+3),0,...smokeParamsArr.slice(i*4,i*4+4)]),nativeLamps:{cobra:cobraLampSites,point:[...streetPointSites,...(parkLampSites||[]).map(s=>({x:s.x,y:s.y,z:s.z,color:0xffe4b4,intensity:32,dist:14}))]}};\n  const treeField = createTreeField(scene, treePositions);');
    // Pass source names explicitly. Do not reference subway matrix arrays
    // in the helper before their declaration (earlier street groups use it).
    replace('function addMatrixArrayInstanced(geo, mat, matrices, castShadow = true) {','function addMatrixArrayInstanced(geo, mat, matrices, castShadow = true, nativeName = "") {');
    replace('addMatrixArrayInstanced(unitBox, subwayRailingMat, subwayRailMatrices);','addMatrixArrayInstanced(unitBox, subwayRailingMat, subwayRailMatrices, true, "V14-Subway-Entrance");');
    replace('addMatrixArrayInstanced(unitCyl, subwayRailingMat, subwayPostMatrices);','addMatrixArrayInstanced(unitCyl, subwayRailingMat, subwayPostMatrices, true, "V14-Subway-Post");');
    replace('addMatrixArrayInstanced(new THREE.SphereGeometry(1, 10, 10), subwayGlobeMat, subwayGlobeMatrices, false);','addMatrixArrayInstanced(new THREE.SphereGeometry(1, 10, 10), subwayGlobeMat, subwayGlobeMatrices, false, "V14-Subway-Globe");');
    // Capture static signal housing and unlit lens color, not frozen live signals.
    replace('    group.add(inst);',`    if(mat===aveSignalLensMat||mat===streetSignalLensMat||mat===walkSignalGlow)inst.userData.nativeRGB=0x14181e;
    else if(mat===streetBladeMat)inst.userData.nativeRGB=0x0d6b3f;
    else if(mat===lampBulbGlow)inst.userData.nativeRGB=0xfefdf1;
    else if(mat===pedGlobeGlow){inst.userData.nativeRGB=0xfefdf2;inst.name='V14-Pedestrian-Globe';}
    if(geo===pedLampPostGeo)inst.name='V14-Pedestrian-Post';
    if(nativeName)inst.name=nativeName;
    if(mat===aveSignalLensMat){inst.name='V14-Avenue-Signal-Lens';inst.userData.nativeSignalJunctions=aveJunctions;}
    if(mat===streetSignalLensMat){inst.name='V14-Street-Signal-Lens';inst.userData.nativeSignalJunctions=streetJunctions;}
    group.add(inst);`);
    replace('    group.add(shaft);','    // Volumetric shafts are not opaque geometry.');
    replace('  group.add(steamInstancedSprites);','  // Steam sprites require their original transparent animation.');
    return src;
}
