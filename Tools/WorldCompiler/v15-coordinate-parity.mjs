// A shared binary lattice within the +/-512 m pilot, not a city-wide format.
// 1/16384 m increments are exactly representable in both local and world Float32.
// This does not alter the DEM's one-metre sample spacing or measurement accuracy.
export function pilotCoordinate(x){
  if(!Number.isFinite(x)||x< -512-1e-8||x>512+1e-8)throw Error('pilot coordinate range');
  return Math.round(Math.max(-512,Math.min(512,x))*16384)/16384;
}


// Regional grid is independent of the frozen pilot ABI. 1/8192 m is
// exactly representable as world Float32 through +/-1536 m, and also
// as a local vertex in a 64 m cell. The larger world is not rounded to
// the old pilot extent. Do not change the original pilot quantizer.
export const REGIONAL_COORDINATE_STEP=8192;
export function regionalCoordinate(value){
    if(!Number.isFinite(value)||value< -1536-1e-8||value>1536+1e-8)
        throw Error('regional coordinate extent');
    const bounded=Math.max(-1536,Math.min(1536,value));
    const x=Math.round(bounded*REGIONAL_COORDINATE_STEP)/REGIONAL_COORDINATE_STEP;
    if(Math.fround(x)!==x)throw Error('regional coordinate Float32 parity');
    return x;
}
