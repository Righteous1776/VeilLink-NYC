import {captureWebGPUFrame} from '../Runtime/webgpu-visual-evidence.mjs';
window.nycProbeWebGPU=async()=>{
 if(!navigator.gpu)return {status:'BLOCKED',reason:'no navigator.gpu'};
 const adapter=await navigator.gpu.requestAdapter();
 if(!adapter)return {status:'BLOCKED',reason:'no adapter'};
 const device=await adapter.requestDevice();
 const canvas=document.createElement('canvas');canvas.width=844;canvas.height=390;document.body.appendChild(canvas);
 const context=canvas.getContext('webgpu'),format=navigator.gpu.getPreferredCanvasFormat();
 context.configure({device,format,usage:GPUTextureUsage.RENDER_ATTACHMENT|GPUTextureUsage.COPY_SRC,alphaMode:'opaque'});
 const shader=device.createShaderModule({code:'@vertex fn vs(@builtin(vertex_index) i:u32)->@builtin(position) vec4f {var p=array<vec2f,3>(vec2f(-1.,-1.),vec2f(3.,-1.),vec2f(-1.,3.));return vec4f(p[i],0.,1.);} @fragment fn fs(@builtin(position) p:vec4f)->@location(0) vec4f {return vec4f(p.x/844.,p.y/390.,0.4,1.);}'});
 const pipeline=device.createRenderPipeline({layout:'auto',vertex:{module:shader,entryPoint:'vs'},fragment:{module:shader,entryPoint:'fs',targets:[{format}]},primitive:{topology:'triangle-list'}});
 function draw(black){
   const encoder=device.createCommandEncoder(),pass=encoder.beginRenderPass({colorAttachments:[{view:context.getCurrentTexture().createView(),clearValue:{r:0,g:0,b:0,a:1},loadOp:'clear',storeOp:'store'}]});
   if(!black){pass.setPipeline(pipeline);pass.draw(3);}pass.end();device.queue.submit([encoder.finish()]);
   return captureWebGPUFrame(device,context,844,390);
 }
 const positive=await draw(false),negative=await draw(true);
 device.destroy();
 if(positive.outcome!=='verified'||negative.outcome!=='suspect')throw Error('actual WebGPU readback did not distinguish gradient and black '+JSON.stringify({positive,negative}));
 return {status:'PASS',format,positive,negative};
};
