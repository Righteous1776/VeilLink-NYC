// Original street-detail shaft positions before the opaque capture discards them.
export function buildCanyonShafts(source,fromOldFrame){
 const a='  const canyonShafts = [',b='  for (const cs of canyonShafts) {';
 if(source.split(a).length!==2||source.split(b).length!==2)throw Error('source canyon shaft anchors');
 const rows=new Function(source.slice(source.indexOf(a),source.indexOf(b))+';return canyonShafts;')();
 if(rows.length!==6)throw Error('source canyon shaft count');
 return rows.map(cs=>{
  const p=fromOldFrame(cs.x,cs.z);
  const row=[p.x,cs.y,p.z,0,.12,cs.rotY,cs.rotZ,0];
  if(!row.every(Number.isFinite)||Math.abs(row[0])>100000||Math.abs(row[2])>100000||row[1]<0||row[1]>100||Math.abs(row[5])>1||Math.abs(row[6])>1)throw Error('source canyon shaft coordinates');
  return row;
 });
}
export function contactOpacity(u,v){
 const smooth=(a,b,x)=>{const t=Math.max(0,Math.min(1,(x-a)/(b-a)));return t*t*(3-2*t)};
 const x=Math.abs(u*2-1),y=Math.abs(v*2-1),qx=x-.64,qy=y-.70;
 const d=Math.hypot(Math.max(qx,0),Math.max(qy,0))+Math.min(Math.max(qx,qy),0);
 return Math.min(.88,.72*(1-smooth(-.14,.30,d))+.18*(1-smooth(.12,.76,x))*(1-smooth(.16,.82,y))+.18*(1-smooth(0,.22,Math.hypot((x-.68)*1.4,y-.56))));
}

export function sourceFlareParameters(source){
 const a='const BODY_SPECS = {',b='const lerp = ';
 if(source.split(a).length!==2||source.split(b).length!==2)throw Error('source vehicle flare specification');
 const specs=new Function(source.slice(source.indexOf(a),source.indexOf(b))+';return BODY_SPECS;')();
 return ['sedan','taxi','suv'].map(name=>{
  const s=specs[name];return [name,s.lampX[0],s.lamps[0],s.zFront+.3,s.lampX[1],s.lamps[1],s.zRear-.3];
 });
}
export function nativeFlareWeight(distance,facing){
 const t=Math.max(0,Math.min(1,(facing+.3)/.9));
 return Math.max(0,Math.min(1,(distance-40)/80))/(1+(distance/2000)**2)*(.3+.7*t*t*(3-2*t));
}
