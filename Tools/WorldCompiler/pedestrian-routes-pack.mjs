export function validatePedestrianRoutes(routes){
  if(!Array.isArray(routes)||routes.length<2||routes.length>500000)throw Error('pedestrian route count');
  for(const [i,r] of routes.entries()){
    if(!Array.isArray(r)||r.length<6||r.length>512||!r.slice(0,4).every(v=>Number.isFinite(v)&&Math.abs(v)<=1e6)||
       ![0,1,2].includes(r[4])||(r[4]===2&&Math.hypot(r[2]-r[0],r[3]-r[1])>64)||Math.hypot(r[2]-r[0],r[3]-r[1])<.009||Math.hypot(r[2]-r[0],r[3]-r[1])>10000)throw Error('pedestrian route '+i);
    for(const id of r.slice(5)){
      if(!Number.isInteger(id)||id<0||id>=routes.length||id===i||!Array.isArray(routes[id])||
         Math.hypot(r[2]-routes[id][0],r[3]-routes[id][1])>.05)throw Error('pedestrian link '+i+' -> '+id);
    }
  }
  return routes;
}
