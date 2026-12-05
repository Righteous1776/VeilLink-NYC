// r187-specific startup scheduling. No compatibility renderer, no lower
// resolution. Match RenderPipeline.render's tone/output/XR state, use the
// original PassNode setup/update, then skip ONLY the duplicate scene update
// during the same original graph draw. All effects and MRT stay intact.
// Every actual framebuffer proof still happens in V7LiveFrames.finish.
const warmedScene=new WeakSet();
export async function stageV7OriginalFrame({renderer,scenePass,renderPipeline,THREE,check,drain,emit}){
  if(THREE.REVISION!=='187')throw Error('staged renderer requires pinned r187');
  check();
  const before={tone:renderer.toneMapping,space:renderer.outputColorSpace,xr:renderer.xr.enabled,
    target:renderer.getRenderTarget(),mrt:renderer.getMRT()};
  const original=scenePass.updateBefore;
  const cooperative=typeof scenePass._nycUpdateBeforeCooperative==='function'&&!warmedScene.has(renderer);
  if(renderer.__nycCooperativeFrame)throw Error('overlapping cooperative frame');
  let batches=0;
  if(typeof original!=='function'||typeof scenePass.setup!=='function'||before.target!==null||before.mrt!==null)
    throw Error('unexpected staged render state');
  const size=renderer.getDrawingBufferSize(new THREE.Vector2());
  const camera=scenePass.camera;
  if(size.x<=64||size.y<=64)throw Error('staged drawable not full size');
  // Same configuration as PassNode.setup in pinned r187; no copied shader.
  scenePass.setup({renderer});
  emit('v7-staged-scene-mrt-begin');
  renderer.__nycCooperativeFrame=true;
  try {
  try{
    renderer.toneMapping=THREE.NoToneMapping;
    renderer.outputColorSpace=THREE.ColorManagement.workingColorSpace;
    renderer.xr.enabled=false;
    if(cooperative){
      await scenePass._nycUpdateBeforeCooperative({renderer},async(phase,count,object)=>{
        check();batches++;
        if(batches===1||batches%16===0)emit('v7-scene-batch-'+batches);
        try{await drain('v7-scene-batch-'+phase+'-'+count);check();}
        catch(error){throw Error('scene batch '+batches+' '+phase+' '+(object||'')+': '+String(error?.message||error));}
      });
    }else original.call(scenePass,{renderer});
  }finally{
    renderer.setRenderTarget(before.target);renderer.setMRT(before.mrt);
    renderer.xr.enabled=before.xr;renderer.toneMapping=before.tone;renderer.outputColorSpace=before.space;
  }
  emit('v7-staged-scene-mrt-submitted');
  await drain('v7-scene-mrt');check();
  if(cooperative)warmedScene.add(renderer);
  emit('v7-staged-scene-mrt-completed');
  const now=renderer.getDrawingBufferSize(new THREE.Vector2());
  if(now.x!==size.x||now.y!==size.y||scenePass.camera!==camera)throw Error('staged scene changed before composite');
  let skipped=0;
  scenePass.updateBefore=function(frame){
    if(frame.renderer!==renderer||++skipped!==1)throw Error('unexpected repeated scene pass');
    check();
  };
  emit('v7-staged-postfx-begin');
  try{
    renderPipeline.render();
    if(skipped!==1)throw Error('original graph did not consume staged scene pass');
  }finally{
    scenePass.updateBefore=original;
    renderer.setRenderTarget(before.target);renderer.setMRT(before.mrt);
    renderer.xr.enabled=before.xr;renderer.toneMapping=before.tone;renderer.outputColorSpace=before.space;
  }
  check();
  emit('v7-staged-postfx-submitted');
  } finally {renderer.__nycCooperativeFrame=false;}
}
