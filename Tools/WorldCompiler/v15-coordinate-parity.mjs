// A shared binary lattice within the +/-512 m pilot, not a city-wide format.
// 1/16384 m increments are exactly representable in both local and world Float32.
// This does not alter the DEM's one-metre sample spacing or measurement accuracy.
export function pilotCoordinate(x){
  if(!Number.isFinite(x)||x< -512-1e-8||x>512+1e-8)throw Error('pilot coordinate range');
  return Math.round(Math.max(-512,Math.min(512,x))*16384)/16384;
}
