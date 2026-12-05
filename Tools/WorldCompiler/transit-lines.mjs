// Deterministic bounded fictional shuttle lines using the original lane graph.
export function validateTransitLines(lanes,stops,legs){
 if(!Array.isArray(stops)||!Array.isArray(legs)||!legs.length||legs.length>64||legs.length%2)throw Error('transit lines count');
 const stopIDs=new Set(stops.map(s=>s.lane)),starts=new Map();
 for(const leg of legs){
  if(!Array.isArray(leg)||leg.length<2||leg.length>512||leg[0]===leg.at(-1)||!stopIDs.has(leg[0])||!stopIDs.has(leg.at(-1))||starts.has(leg[0]))throw Error('transit leg endpoints');
  if(new Set(leg).size!==leg.length)throw Error('cyclic leg');
  for(let i=0;i<leg.length;i++){
   const id=leg[i];
   if(!Number.isInteger(id)||id<0||id>=lanes.length||(i&&!lanes[leg[i-1]].links.includes(id)))throw Error('transit leg adjacency');
  }
  starts.set(leg[0],leg);
 }
 for(const leg of legs){
  if(starts.get(leg.at(-1))?.at(-1)!==leg[0]||leg.slice(1,-1).some(id=>starts.has(id)))throw Error('transit reciprocal/interior endpoints');
 }
 return legs;
}
export function buildTransitLines(lanes,stops){
 const available=new Set(stops.map(s=>s.lane)),endpoints=new Set(),interior=new Set(),legs=[];
 function search(origin,accept){
  const queue=[origin],parent=new Map([[origin,-1]]);
  for(let i=0;i<queue.length&&i<4096;i++){
   const u=queue[i];
   if(u!==origin&&accept(u)){
    const path=[];for(let v=u;v!==-1;v=parent.get(v))path.push(v);
    if(path.length<=512)return path.reverse();
   }
   if(u!==origin&&endpoints.has(u))continue;
   for(const v of lanes[u].links){if(!parent.has(v)&&parent.size<8192){parent.set(v,u);queue.push(v);}}
  }
  return null;
 }
 // At most 256 start attempts; no unbounded all-pairs graph search.
 let attempts=0;
 for(const a of available){
  if(legs.length>=64||attempts++>=256)break;
  if(endpoints.has(a)||interior.has(a))continue;
  const ab=search(a,b=>available.has(b)&&!endpoints.has(b)&&!interior.has(b));
  if(!ab)continue;
  const b=ab.at(-1),ba=search(b,v=>v===a);
  if(!ba)continue;
  if([...ab.slice(1,-1),...ba.slice(1,-1)].some(v=>endpoints.has(v)||v===a||v===b))continue;
  endpoints.add(a);endpoints.add(b);
  for(const v of [...ab.slice(1,-1),...ba.slice(1,-1)])interior.add(v);
  legs.push(ab,ba);
 }
 return validateTransitLines(lanes,stops,legs);
}
