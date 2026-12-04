import {classifySamples} from './render-evidence.mjs';

// r187 configures GPUCanvasContext with RENDER_ATTACHMENT | COPY_SRC.
// Capture the *current* swap-chain texture before the caller yields. Never
// request a new texture after awaiting queue completion. Supports 8-bit
// display textures only; unsupported/failed readback is never positive proof.
export function captureWebGPUFrame(device,context,width,height,timeoutMs=15000){
  let buffer,scope=false,validation;
  const unavailable=reason=>({outcome:'unverified',reason});
  try{
    if(!device||!context||!Number.isInteger(width)||!Number.isInteger(height)||width<2||height<2)
      return Promise.resolve(unavailable('invalid-drawable'));
    const tex=context.getCurrentTexture();
    const format=tex.format;
    if(tex.width!==width||tex.height!==height||!['bgra8unorm','rgba8unorm','bgra8unorm-srgb','rgba8unorm-srgb'].includes(format)||
       !(tex.usage&GPUTextureUsage.COPY_SRC))return Promise.resolve(unavailable('unsupported-current-texture'));
    device.pushErrorScope('validation');scope=true;
    buffer=device.createBuffer({size:64,usage:GPUBufferUsage.COPY_DST|GPUBufferUsage.MAP_READ});
    const encoder=device.createCommandEncoder({label:'NYC display proof'});
    let offset=0;
    for(const y of [.125,.375,.625,.875])for(const x of [.125,.375,.625,.875]){
      encoder.copyTextureToBuffer({texture:tex,origin:{x:Math.floor(x*(width-1)),y:Math.floor(y*(height-1)),z:0}},
        {buffer,offset},{width:1,height:1,depthOrArrayLayers:1});offset+=4;
    }
    device.queue.submit([encoder.finish()]);
    // Error scope is popped synchronously after encoding/submission.
    validation=device.popErrorScope();scope=false;
    let timer;
    const failed=device.lost.then(()=>{throw Error('device-lost')});
    const work=Promise.all([validation,device.queue.onSubmittedWorkDone(),buffer.mapAsync(GPUMapMode.READ)]);
    return Promise.race([work,failed,new Promise((_,reject)=>{timer=setTimeout(()=>reject(Error('readback-timeout')),timeoutMs)})]).then(([err])=>{
      if(err)return unavailable('validation-error');
      const rgba=new Uint8Array(buffer.getMappedRange()).slice();
      if(format.startsWith('bgra'))for(let k=0;k<64;k+=4)[rgba[k],rgba[k+2]]=[rgba[k+2],rgba[k]];
      return {...classifySamples(rgba),rgba:Array.from(rgba)};
    }).catch(error=>({outcome:String(error?.message)==='device-lost'?'failed':'unverified',reason:String(error?.message||error)}))
      .finally(()=>{clearTimeout(timer);try{if(buffer.mapState==='mapped')buffer.unmap();}finally{buffer.destroy();}});
  }catch(error){
    if(scope)try{device.popErrorScope().catch(()=>{});}catch{}
    try{buffer?.destroy();}catch{}
    return Promise.resolve(unavailable(String(error?.message||error)));
  }
}
