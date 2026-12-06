// Native-only detail; original scene and site transforms remain unchanged.
export function injectManhattanDetail(source){
 const replace=(a,b)=>{if(source.split(a).length!==2)throw Error('V13 detail anchor '+a);source=source.replace(a,b);};
 const after=(a,b)=>replace(a,a+'\n'+b);
 after("    fitToSite([esb], site('Empire State Building'), c0, { height: 443 });",`
    for(const z of [-13.02,13.02])for(const x of [-15,-10,-5,0,5,10,15]){
      const rib=new THREE.Mesh(new THREE.BoxGeometry(.28,104,.22),limestoneTrimMat);
      rib.position.set(x,140,z);esb.add(rib);
    }
    for(const [y,w,d] of [[56,54,38],[84,44,32],[196,35,26],[220,29,21],[238,23,17]])for(const sign of [-1,1]){
      const ledge=new THREE.Mesh(new THREE.BoxGeometry(w,.32,.34),limestoneTrimMat);
      ledge.position.set(0,y-.22,sign*d*.5);esb.add(ledge);
    }`);
 after("    fitToSite([chrysler], site('Chrysler Building'), c0, { height: 319 });",`
    let detailY=172;
    for(let t=0;t<7;t++){
      const u=t/7,w=22.8*(1-u*.72),h=6.8*(1-u*.16);
      for(const sign of [-1,1])for(const f of [-.30,0,.30]){
        const vz=new THREE.Mesh(new THREE.BoxGeometry(.14,h*.84,.16),stainlessSteelMat);
        vz.position.set(w*f,detailY+h*.5,sign*w*.5);chrysler.add(vz);
        const vx=new THREE.Mesh(new THREE.BoxGeometry(.16,h*.84,.14),stainlessSteelMat);
        vx.position.set(sign*w*.5,detailY+h*.5,w*f);chrysler.add(vx);
      }
      detailY+=h;
    }`);
 after("    fitToSite([gctGroup], unionSite('Grand Central Terminal', 'MetLife Building'), c0, { height: 246 });",`
    for(const cx of [-25.5,-23,-9.8,-7.2,7.2,9.8,23,25.5]){
      for(const [y,r,h] of [[3.35,.84,.38],[3.8,.76,.28],[20.65,.78,.42],[21.2,.90,.36]]){
        const moulding=new THREE.Mesh(new THREE.CylinderGeometry(r,r,h,20),limestoneTrimMat);
        moulding.position.set(cx,y,28.45);gctGroup.add(moulding);
      }
      for(let i=0;i<12;i++){
        const a=i*Math.PI*2/12;
        const flute=new THREE.Mesh(new THREE.CylinderGeometry(.045,.045,15.8,6),limestoneTrimMat);
        flute.position.set(cx+.635*Math.cos(a),12.2,28.45+.635*Math.sin(a));gctGroup.add(flute);
      }
    }`);
 // Replace the explicit cuboid proxy with an authored stylized reclining
 // lion. All new shapes fit inside the old 2.6 x 1.4 x 1.2 envelope.
 replace('      const lion = new THREE.Mesh(new THREE.BoxGeometry(2.6, 1.4, 1.2), limestoneTrimMat);',`
      const lion=new THREE.Group();
      function lionForm(rx,ry,rz,x,y,z,segments=16){
        const sculpt=new THREE.Mesh(new THREE.SphereGeometry(1,segments,12),limestoneTrimMat);
        sculpt.scale.set(rx,ry,rz);sculpt.position.set(x,y,z);lion.add(sculpt);
      }
      lionForm(.83,.36,.42,-.27,-.10,0,24);
      lionForm(.39,.56,.46,.48,.04,0,24);
      lionForm(.28,.29,.27,.78,.29,0,20);
      lionForm(.19,.13,.18,1.04,.19,0,16);
      for(const side of [-1,1]){
        lionForm(.15,.14,.11,.70,.53,side*.20,12);
        lionForm(.45,.115,.18,.68,-.48,side*.28,16);
        lionForm(.29,.22,.19,-.78,-.36,side*.27,16);
        lionForm(.19,.10,.12,-.76,-.45,side*.39,12);
      }
      lionForm(.36,.10,.10,-.90,-.38,-.42,16);`);
 after("    fitToSite([owtcGroup], site('One World Trade Center'), c0, { height: 541, horizontal: 1.27 }); // a 61 m square base",`
    for(const y of [13,23,33,43])for(const sign of [-1,1]){
      const ns=new THREE.Mesh(new THREE.BoxGeometry(48.8,.18,.16),podiumFinMat);
      ns.position.set(0,y,sign*24.12);owtcGroup.add(ns);
      const ew=new THREE.Mesh(new THREE.BoxGeometry(.16,.18,48.8),podiumFinMat);
      ew.position.set(sign*24.12,y,0);owtcGroup.add(ew);
    }`);
 return source;
}
