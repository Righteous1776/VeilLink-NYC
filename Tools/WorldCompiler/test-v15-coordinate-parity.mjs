import assert from 'node:assert/strict';
import {pilotCoordinate} from './v15-coordinate-parity.mjs';
let seed=137;
for(let k=0;k<100000;k++){
  seed=(Math.imul(seed,1664525)+1013904223)>>>0;
  const raw=seed/4294967296*1024-512,world=pilotCoordinate(raw);
  const origin=Math.min(7,Math.floor(world/64))*64;
  const local=Math.fround(world-origin);
  assert.equal(Math.fround(local+origin),world);
  assert.ok(Math.abs(raw-world)<=1/32768+1e-12);
}
for(let cell=-8;cell<8;cell++){
  const x=cell*64;
  assert.equal(pilotCoordinate(x),x);
  if(cell>-8)assert.equal(Math.fround(Math.fround(x-(cell-1)*64)+(cell-1)*64),x);
}
assert.throws(()=>pilotCoordinate(Infinity));assert.throws(()=>pilotCoordinate(513));
console.log('V15 pilot shared Float32 coordinate parity 100000 samples PASS');
