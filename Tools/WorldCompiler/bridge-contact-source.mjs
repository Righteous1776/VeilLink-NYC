// Build-time only: tag the actual authored upper roadway beam, before material
// batching. No changes to authored positions, dimensions, matrices or visuals.
// A strict anchor failure stops the capture rather than guessing by colour,
// height, mesh name, bounding box, bridge material or proximity to waterways.
export const bridgeIDs=Object.freeze(['brooklyn','gwb','manhattan','queensboro','verrazzano','williamsburg']);
export function injectBridgeContactIdentity(source){
  function replace(a,b){
    if(source.split(a).length!==2)throw Error('bridge contact source anchor: '+a);
    source=source.replace(a,b);
  }
  replace('beam(material, p0, p1, a, b, ref = null) {',
          'beam(material, p0, p1, a, b, ref = null, nativeContact = null) {');
  replace('      mid.addVectors(p0, p1).multiplyScalar(0.5);\n      m.setPosition(mid);\n      push(material, m);',
          '      mid.addVectors(p0, p1).multiplyScalar(0.5);\n      m.setPosition(mid);\n      if(nativeContact)m.nativeBridgeContact=nativeContact;\n      push(material, m);');
  replace('        mats.forEach((m, i) => mesh.setMatrixAt(i, m));',
          '        mats.forEach((m, i) => mesh.setMatrixAt(i, m));\n'+
          '        const nativeContacts=mats.map(m=>m.nativeBridgeContact??null);\n'+
          '        if(nativeContacts.some(Boolean))mesh.userData.nativeBridgeContacts=nativeContacts;');
  const deck='    B.beam(mats.deck, at(t0, 0, y0 - 1.1), at(t1, 0, y1 - 1.1), 2.2, W);';
  replace(deck,deck.slice(0,-2)+', null, {id:spec.id, segment:i, segments:n, t0, t1, width:W});');
  return source;
}

// Used in the browser capture bundle. Select the two authored LOCAL top-face
// triangles of the tagged box, never a world-space height/normal heuristic.
// Each source ordinal points into the already emitted visible triangle stream.
export function recordBridgeContact(rows,tag,positions,indices,start){
  if(!tag||positions.itemSize!==3||!indices||indices.count!==36||
     !Number.isInteger(start)||start<0)throw Error('bridge contact mesh topology');
  const top=[],cornerRefs=[-1,-1,-1,-1];
  for(let i=0;i<indices.count;i+=3){
    const vertices=[indices.getX(i),indices.getX(i+1),indices.getX(i+2)];
    if(vertices.some(v=>!Number.isInteger(v)||v<0||v>=positions.count))throw Error('bridge contact index');
    if(vertices.every(v=>positions.getY(v)===.5)){
      vertices.forEach((v,j)=>{
        const x=positions.getX(v),z=positions.getZ(v);
        if(Math.abs(x)!==.5||Math.abs(z)!==.5)throw Error('bridge contact box corner');
        const corner=(x>.0?2:0)+(z>.0?1:0);
        if(cornerRefs[corner]<0)cornerRefs[corner]=top.length*3+j;
      });
      top.push(start+i/3);
    }
  }
  if(top.length!==2||cornerRefs.some(i=>i<0))throw Error('bridge contact top face count');
  rows.push({...tag,ordinals:top,cornerRefs});
}
