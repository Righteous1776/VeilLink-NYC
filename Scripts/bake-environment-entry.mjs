// Build-time only: original atmospheric sky and r187 PMREM, without the city.
import * as THREE from 'three/webgpu';
import { LightingSystem } from '../Engine/Scene/js/lighting.js';
window.nycBakeEnvironment = async function(preset) {
  const renderer = new THREE.WebGPURenderer({forceWebGL:true,antialias:true,reversedDepthBuffer:false});
  renderer.setSize(1,1);
  await renderer.init();
  const gl=renderer.backend.gl;
  if(!gl || gl.isContextLost())throw Error('baker WebGL2 unavailable');
  const lighting=new LightingSystem(new THREE.Scene(),renderer,true);
  let target,fb;
  const entries=[];
  let nonzero=0;
  try {
    lighting.applyPreset(preset,true,true);
    lighting.bakeEnvironmentMap();
    target=lighting.envRenderTarget;
    if(gl.isContextLost() || target.width!==256 || target.texture.mipmaps.length!==6)throw Error('invalid r187 PMREM output');
    const handle=renderer.backend.get(target.texture).textureGPU;
    fb=gl.createFramebuffer();
    if(!handle || !fb)throw Error('HDR readback allocation failed');
    renderer.backend.state.bindFramebuffer(gl.READ_FRAMEBUFFER,fb);
    for(let lod=0;lod<6;lod++)for(let face=0;face<6;face++){
      const size=256>>lod;
      gl.framebufferTexture2D(gl.READ_FRAMEBUFFER,gl.COLOR_ATTACHMENT0,gl.TEXTURE_CUBE_MAP_POSITIVE_X+face,handle,lod);
      if(gl.checkFramebufferStatus(gl.READ_FRAMEBUFFER)!==gl.FRAMEBUFFER_COMPLETE)throw Error('incomplete HDR framebuffer '+lod+'/'+face);
      const pixels=new Float32Array(size*size*4);
      gl.readPixels(0,0,size,size,gl.RGBA,gl.FLOAT,pixels);
      if(gl.getError()!==gl.NO_ERROR || gl.isContextLost())throw Error('HDR readback failed '+lod+'/'+face);
      const bytes=new Uint8Array(pixels.length*2),view=new DataView(bytes.buffer);
      for(let i=0;i<pixels.length;i++){
        if(!Number.isFinite(pixels[i]) || Math.abs(pixels[i])>65504)throw Error('invalid HDR texel');
        if(i%4!==3 && pixels[i]!==0)nonzero++;
        view.setUint16(i*2,THREE.DataUtils.toHalfFloat(pixels[i]),true);
      }
      let binary='';
      for(let i=0;i<bytes.length;i+=32768)binary+=String.fromCharCode(...bytes.subarray(i,i+32768));
      entries.push({lod,face,size,data:btoa(binary)});
    }
    if(!nonzero)throw Error('black PMREM output');
    return {three:THREE.REVISION,preset,entries};
  } finally {
    if(fb){renderer.backend.state.bindFramebuffer(gl.READ_FRAMEBUFFER,null);gl.deleteFramebuffer(fb);}
    target?.dispose();lighting.releaseEnvironmentScratch();renderer.dispose();
  }
};
