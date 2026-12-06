// Recover original analytic water-reflection geography, not arbitrary skyline boxes.
export function buildWaterReflection(source,geo){
 const a='const IB = ISLAND_BOUNDS;',b='  // A shoreline x(z)';
 const start=source.indexOf(a,source.indexOf('function createWaterMaterial()')),end=source.indexOf(b,start);
 if(start<0||end<=start)throw Error('water reflection source anchors');
 const {ISLAND_BOUNDS,CENTRAL_PARK_BOUNDS,getIslandBoundsAtZ,NJ_SHORELINE_POLYGON,LONG_ISLAND_POLYGONS,streetZ}=geo;
 const result=new Function('ISLAND_BOUNDS','getIslandBoundsAtZ','NJ_SHORELINE_POLYGON','LONG_ISLAND_POLYGONS',source.slice(start,end)+';return {MANHATTAN_BOXES,westShore,eastShore};')(ISLAND_BOUNDS,getIslandBoundsAtZ,NJ_SHORELINE_POLYGON,LONG_ISLAND_POLYGONS);
 const {MANHATTAN_BOXES:boxes,westShore:west,eastShore:east}=result;
 if(!boxes.length||boxes.length>16||west.length<2||west.length>32||east.length!==west.length)throw Error('water reflection geography count');
 const p=CENTRAL_PARK_BOUNDS,ib=ISLAND_BOUNDS;
 const rows=[[boxes.length,west.length,ib.minZ,ib.maxZ],[p.minX,p.minZ,p.maxX,p.maxZ],[streetZ(80),streetZ(60),streetZ(28),streetZ(14)],[streetZ(62),streetZ(57),streetZ(30),streetZ(25)]];
 for(let i=0;i<16;i++)rows.push(boxes[i]??[0,0,0,0]);
 for(let i=0;i<32;i++){
  if(i>=west.length){rows.push([0,0,0,0]);continue}
  if(west[i][0]!==east[i][0]||(i&&west[i][0]<=west[i-1][0]))throw Error('shore control order');
  rows.push([west[i][0],west[i][1],east[i][1],0]);
 }
 if(rows.flat().some(v=>!Number.isFinite(v)||Math.abs(v)>100000))throw Error('water reflection coordinate');
 return rows;
}
