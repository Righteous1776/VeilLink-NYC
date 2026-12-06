// Exact original deterministic FFT generator, without loading the TSL graph.
// The compiler passes Three.js DataUtils and captures the generated mip chain.
export function extractWaterWaveSource(source){
 const a='let _waterWaveTexture = null;',b='// Share of the window';
 if(source.split(a).length!==2||source.split(b).length!==2||source.indexOf(a)>=source.indexOf(b))throw Error('source wave generator anchors');
 return source.slice(source.indexOf(a),source.indexOf(b));
}
export function buildWaterWaveMips(source,toHalfFloat){
 class DataTexture{constructor(data,width,height){this.image={data,width,height}}}
 const THREE={DataTexture,DataUtils:{toHalfFloat},RGBAFormat:1,HalfFloatType:2,RepeatWrapping:3,LinearFilter:4,LinearMipmapLinearFilter:5};
 const texture=new Function('THREE',extractWaterWaveSource(source)+';return getWaterWaveTexture();')(THREE);
 if(texture.generateMipmaps!==false||texture.anisotropy!==8||texture.mipmaps.length!==9)throw Error('source wave sampling contract');
 return texture.mipmaps;
}
export function decodeHalf(bits){
 const sign=bits&32768?-1:1,exp=(bits>>10)&31,m=bits&1023;
 return exp===31?(m?NaN:sign*Infinity):exp===0?sign*m*2**-24:sign*(1+m/1024)*2**(exp-15);
}
export function verifyWaterWaveMips(levels){
 if(levels.length!==9)throw Error('wave mip count');
 let prior=null,statistics=null;
 for(let k=0;k<9;k++){
  const w=256>>k,level=levels[k];
  if(level.width!==w||level.height!==w||level.data.length!==w*w*4)throw Error('wave mip dimensions');
  const data=Array.from(level.data,decodeHalf);
  let sx=0,sz=0,energy=0,height=0,hsq=0,minVariance=Infinity,maxVariance=-Infinity;
  for(let i=0;i<data.length;i+=4){
   const [x,z,m,h]=data.slice(i,i+4);
   if(![x,z,m,h].every(Number.isFinite)||m<0)throw Error('nonfinite wave moment');
   const variance=m-x*x-z*z;
   // Half conversion in the original can round the moments separately.
   if(variance<-.005*Math.max(1,m))throw Error('invalid wave variance');
   minVariance=Math.min(minVariance,variance);maxVariance=Math.max(maxVariance,variance);
   sx+=x;sz+=z;energy+=m;height+=h;hsq+=h*h;
  }
  const n=w*w;
  if(k===0){
   statistics={meanSlope:[sx/n,sz/n],meanHeight:height/n,slopeMoment:energy/n,heightRMS:Math.sqrt(hsq/n)};
   if(Math.abs(sx/n)>.002||Math.abs(sz/n)>.002||Math.abs(height/n)>.002||Math.abs(energy/n-1)>.005||Math.abs(Math.sqrt(hsq/n)-1)>.005)throw Error('source wave normalization');
  }else{
   for(let y=0;y<w;y++)for(let x=0;x<w;x++)for(let c=0;c<4;c++){
    const a=(2*y*2*w+2*x)*4+c;
    const mean=(prior[a]+prior[a+4]+prior[a+8*w]+prior[a+8*w+4])*.25;
    if(Math.abs(data[(y*w+x)*4+c]-mean)>.004*Math.max(1,Math.abs(mean)))throw Error('source wave mip moment conservation');
   }
  }
  if(k===8&&(Math.abs(data[0])>.002||Math.abs(data[1])>.002||Math.abs(data[2]-1)>.005||Math.abs(data[3])>.002))throw Error('wave terminal moments');
  prior=data;
 }
 return statistics;
}
