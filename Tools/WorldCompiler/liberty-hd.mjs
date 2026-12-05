// Original procedural enhancement, scoped to native terrain capture.
// Keep the upstream function intact, and measure its exact mesh baseline.
// No external model, online download, or original collision changes.
export function injectLibertyHD(source){
 const start=source.indexOf('function buildStatueOfLiberty(parts, mats) {');
 const end=source.indexOf('// Ellis Island:',start);
 if(start<0||end<0)throw Error('Liberty source boundary');
 const original=source.slice(start,end);
 let hd=original.replace('function buildStatueOfLiberty(parts, mats)','function nativeBuildLibertyHD(parts, mats)');
 const replace=(a,b)=>{if(hd.split(a).length!==2)throw Error('Liberty geometry anchor '+a);hd=hd.replace(a,b);};
 replace('new THREE.CylinderGeometry(0.4, 0.46, 5.2, 8)','new THREE.CylinderGeometry(0.4, 0.46, 5.2, 16)');
 replace('  const robe = new THREE.LatheGeometry([','  const robeProfile = [');
 replace('  ].map(([r, y]) => new THREE.Vector2(r, y)), 20);',`  ];
  // Preserve the authored radial profile; sample the original piecewise
  // profile at closer intervals, with tapered, sculpted drapery relief.
  const dense=[];
  for(let i=0;i<robeProfile.length-1;i++){
    const a=robeProfile[i],b=robeProfile[i+1],n=Math.ceil((b[1]-a[1])/0.75);
    for(let j=0;j<n;j++)dense.push(new THREE.Vector2(THREE.MathUtils.lerp(a[0],b[0],j/n),THREE.MathUtils.lerp(a[1],b[1],j/n)));
  }
  dense.push(new THREE.Vector2(...robeProfile[robeProfile.length-1]));
  const robe=new THREE.LatheGeometry(dense,64);
  const rp=robe.attributes.position;
  for(let i=0;i<rp.count;i++){
    const x=rp.getX(i),y=rp.getY(i),z=rp.getZ(i),angle=Math.atan2(x,z);
    const taper=Math.sin(Math.PI*y/28.4)**0.65;
    const fold=0.19*Math.sin(angle*11+y*.15)+0.085*Math.sin(angle*23-y*.19);
    const drape=0.18*Math.sin(angle*3+y*.42)*Math.sin(angle*3+y*.42);
    const r=Math.hypot(x,z),scale=r>1e-6?1+taper*(fold-drape)/r:1;
    rp.setXYZ(i,x*scale,y,z*scale);
  }
  rp.needsUpdate=true;robe.computeVertexNormals();`);
 replace('  const head = new THREE.SphereGeometry(1.7, 14, 10);',`  // Integrated relief rather than separate oversized facial primitives.
  const head = new THREE.SphereGeometry(1.7, 48, 32);
  const hp=head.attributes.position;
  for(let i=0;i<hp.count;i++){
    const x=hp.getX(i),y=hp.getY(i),z=hp.getZ(i);
    const bell=(a,b,w,h)=>Math.exp(-(((x-a)/w)**2+((y-b)/h)**2));
    const front=THREE.MathUtils.smoothstep(z,0.35,1.4);
    const nose=.29*bell(0,-.10,.27,.48);
    const brow=.095*(bell(-.58,.39,.44,.13)+bell(.58,.39,.44,.13));
    const eyes=-.09*(bell(-.57,.16,.32,.12)+bell(.57,.16,.32,.12));
    const mouth=-.075*bell(0,-.64,.47,.07);
    const chin=.075*bell(0,-.92,.62,.30);
    const cheek=.065*(bell(-.82,-.20,.42,.38)+bell(.82,-.20,.42,.38));
    hp.setXYZ(i,x*(1-.12*THREE.MathUtils.smoothstep(-y,.4,1.45)),y,z+front*(nose+brow+eyes+mouth+chin+cheek));
  }
  hp.needsUpdate=true;head.computeVertexNormals();`);
 replace('  const ray = new THREE.ConeGeometry(0.28, 3.4, 5);',`  const neck=new THREE.CylinderGeometry(.72,.98,1.65,24);
  parts.add(mats.copper,neck,local(neck,0,28.15,.18));
  const diadem=new THREE.TorusGeometry(1.65,.19,8,48);
  parts.add(mats.copper,diadem,local(diadem,0,31.25,.10,1,1,.94,Math.PI/2));
  const hair=new THREE.SphereGeometry(1.45,32,20,0,Math.PI*2,0,Math.PI*.46);
  parts.add(mats.copper,hair,local(hair,0,30.55,-.28,1,1.02,1));
  const ray = new THREE.ConeGeometry(0.28, 3.4, 8);`);
 replace('new THREE.CylinderGeometry(0.72, 0.95, 12.5, 8)','new THREE.CylinderGeometry(0.72, 0.95, 12.5, 24, 10)');
 replace('  parts.add(mats.copper, arm, local(arm, -3.25, 33.2, 0.2, 1, 1, 1, 0.05, 0, 0.17));',`  const ap=arm.attributes.position;
  for(let i=0;i<ap.count;i++){
    const x=ap.getX(i),y=ap.getY(i),z=ap.getZ(i),r=Math.hypot(x,z);
    if(r>.1){const a=Math.atan2(x,z),relief=.075*Math.sin(a*7+y*.8)*Math.sin(Math.PI*(y+6.25)/12.5);
      ap.setXYZ(i,x*(1+relief/r),y,z*(1+relief/r));}
  }
  ap.needsUpdate=true;arm.computeVertexNormals();
  parts.add(mats.copper, arm, local(arm, -3.25, 33.2, 0.2, 1, 1, 1, 0.05, 0, 0.17));
  const grip=new THREE.SphereGeometry(.66,20,14);
  parts.add(mats.copper,grip,local(grip,-4.32,39.7,.46,1,1.4,.92));`);
 replace('new THREE.CylinderGeometry(0.42, 0.5, 2.6, 8)','new THREE.CylinderGeometry(0.42, 0.5, 2.6, 24)');
 replace('new THREE.CylinderGeometry(1.15, 0.6, 1.3, 10)','new THREE.CylinderGeometry(1.15, 0.6, 1.3, 32)');
 replace('  const flame = new THREE.ConeGeometry(0.85, 2.6, 10);',`  const rim=new THREE.TorusGeometry(1.04,.105,8,32);
  parts.add(mats.torchRim,rim,local(rim,-4.4,42.76,.5,1,1,1,Math.PI/2));
  const flame=new THREE.LatheGeometry([[.65,-1.3],[.83,-.92],[.65,-.42],[.47,.1],[.31,.55],[.16,.95],[0,1.3]].map(([r,y])=>new THREE.Vector2(r,y)),32);
  const fp=flame.attributes.position;
  for(let i=0;i<fp.count;i++){
    const x=fp.getX(i),y=fp.getY(i),z=fp.getZ(i),a=Math.atan2(x,z),r=Math.hypot(x,z);
    const t=(y+1.3)/2.6,scale=1+.13*Math.sin(a*5+t*4)*Math.sin(Math.PI*t);
    fp.setXYZ(i,x*scale+.14*t*t,y,z*scale);
  }
  fp.needsUpdate=true;flame.computeVertexNormals();`);
 replace('new THREE.CylinderGeometry(0.6, 0.75, 7, 8)','new THREE.CylinderGeometry(0.6, 0.75, 7, 24, 5)');
 replace('  parts.add(mats.copper, new THREE.BoxGeometry(1.0, 6.4, 3.4), local(null, 3.6, 21.5, 1.4, 1, 1, 1, 0.25, 0, -0.12));',`  parts.add(mats.copper, new THREE.BoxGeometry(1.0, 6.4, 3.4), local(null, 3.6, 21.5, 1.4, 1, 1, 1, 0.25, 0, -0.12));
  // Tablet relief and supporting palm in the same original pose.
  const hand=new THREE.SphereGeometry(.54,20,12);
  parts.add(mats.copper,hand,local(hand,3.35,23.8,2.85,.9,1.35,.75));
  for(let k=0;k<4;k++){
    parts.add(mats.copper,new THREE.CapsuleGeometry(.105,.50,3,8),local(null,3.68,23.45-k*.25,2.92,1,1,1,.2,0,.65));
  }`);
 const measurement=`
function nativeMeasureLiberty(parts,mats,build,forward){
 const box=new THREE.BoxGeometry(1,1,1).translate(0,.5,0),p=new THREE.Vector3();
 const result={triangles:0,parts:0,min:[Infinity,Infinity,Infinity],max:[-Infinity,-Infinity,-Infinity]};
 function record(g,m){
  result.parts++;const a=g.attributes.position;result.triangles+=(g.index?.count??a.count)/3;
  for(let i=0;i<a.count;i++){p.fromBufferAttribute(a,i);if(m)p.applyMatrix4(m);const v=[p.x,p.y,p.z];
   for(let j=0;j<3;j++){result.min[j]=Math.min(result.min[j],v[j]);result.max[j]=Math.max(result.max[j],v[j]);}}
 }
 const proxy={matrixOf:(...args)=>parts.matrixOf(...args),
  add(mat,g,m){record(g,m);if(forward)parts.add(mat,g,m);else g.dispose();},
  box(mat,x,y,z,w,h,d,ry=0){record(box,parts.matrixOf(x,y,z,w,h,d,0,ry,0));if(forward)parts.box(mat,x,y,z,w,h,d,ry);}
 };
 build(proxy,mats);box.dispose();return result;
}
let nativeLibertyEnhancement;
function nativeCaptureLiberty(parts,mats){
 const baseline=nativeMeasureLiberty(parts,mats,buildStatueOfLiberty,false);
 const enhanced=nativeMeasureLiberty(parts,mats,nativeBuildLibertyHD,true);
 nativeLibertyEnhancement={schema:'nyc-liberty-enhancement.v1',method:'procedural-original-extension',baseline,enhanced};
}
`;
 source=source.slice(0,end)+hd+'\n'+measurement+source.slice(end);
 const call='  buildStatueOfLiberty(parts, lm);';
 if(source.split(call).length!==2)throw Error('Liberty call anchor');
 return source.replace(call,'  nativeCaptureLiberty(parts, lm);');
}
export function verifyLibertyEnhancement(report,index,coverage){
 if(report?.schema!=='nyc-liberty-enhancement.v1'||report.method!=='procedural-original-extension')throw Error('missing Liberty enhancement evidence');
 const {baseline:b,enhanced:e}=report;
 for(const r of [b,e]){
  if(!Number.isSafeInteger(r.triangles)||r.triangles<=0||!Number.isSafeInteger(r.parts)||r.parts<=0||
     !Array.isArray(r.min)||!Array.isArray(r.max)||r.min.length!==3||r.max.length!==3||
     ![...r.min,...r.max].every(Number.isFinite)||r.min.some((v,i)=>v>=r.max[i]))throw Error('invalid Liberty baseline or enhanced geometry');
 }
 if(e.triangles<2*b.triangles||e.triangles>18000||e.parts<=b.parts)throw Error('Liberty detail budget');
 if(e.min.some((v,i)=>Math.abs(v-b.min[i])>.75)||e.max.some((v,i)=>Math.abs(v-b.max[i])>.75))throw Error('Liberty outer envelope changed');
 const row=index.landmarkCoverage.source['statue-of-liberty'],actual=coverage['statue-of-liberty'];
 if(!row||row.sourceTriangles!==e.triangles||!actual||actual.fragments!==row.fragments||actual.normalVertices<actual.fragments*3*.95)throw Error('Liberty compiled coverage mismatch');
 if(actual.min.some((v,i)=>Math.abs(v-e.min[i])>.08)||actual.max.some((v,i)=>Math.abs(v-e.max[i])>.08))throw Error('Liberty compiled bounds mismatch');
 return {baselineTriangles:b.triangles,enhancedTriangles:e.triangles,ratio:e.triangles/b.triangles,fragments:actual.fragments};
}
