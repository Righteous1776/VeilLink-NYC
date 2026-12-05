// r187-specific startup scheduling. No compatibility renderer, no lower
// resolution. Match RenderPipeline.render's tone/output/XR state, use the
// original PassNode setup/update, then skip ONLY the duplicate scene update
// during the same original graph draw. All effects and MRT stay intact.
// Every actual framebuffer proof still happens in V7LiveFrames.finish.
// Use the original r187 ShadowNode.updateShadow state/override-material path.
// Only split its SunShadowNode.renderShadow atlas loop into two submissions.
// Never downscale the atlas, clear the second cascade, or accept partial proof.
export async function stageV7SunShadow({node,renderer,scene,camera,check,drain,emit}){
  const shadow=node?.shadow,atlas=node?.shadowMap;
  if(!shadow || !atlas || shadow.map!==atlas || shadow.getViewportCount()!==2 ||
     typeof node.updateShadow!=='function' || typeof node.renderShadow!=='function')
    throw Error('V7 original two-cascade shadow unavailable');
  const original=node.renderShadow;
  scene.updateMatrixWorld(true);
  if(camera.parent===null)camera.updateMatrixWorld(true);
  const tileWidth=shadow.mapSize.width,tileHeight=shadow.mapSize.height;
  const extents=shadow.getFrameExtents(),width=tileWidth*extents.x,height=tileHeight*extents.y;
  for(let i=0;i<2;i++){
    check();
    emit('v7-shadow-cascade-'+i+'-begin');
    let calls=0;
    node.renderShadow=function(frame){
      if(++calls!==1 || frame.renderer!==renderer || frame.scene!==scene || frame.camera!==camera)throw Error('unexpected shadow frame');
      if(i===0){shadow.updateMatrices(node.light,camera);atlas.setSize(width,height);node._atlasSize.set(width,height);}
      if(atlas.width!==width || atlas.height!==height || shadow.map!==atlas)throw Error('shadow atlas changed');
      const oldName=scene.name;
      try{
        scene.name='Shadow Map [ '+(node.light.name||'ID: '+node.light.id)+' ]';
        renderer.autoClear=false;
        if(i===0)renderer.clear();
        const v=shadow.getViewport(i);
        atlas.viewport.set(tileWidth*v.x,atlas.height-tileHeight*(v.y+v.w),tileWidth*v.z,tileHeight*v.w);
        renderer.render(scene,shadow.getCamera(i));
      }finally{scene.name=oldName;}
    };
    try{node.updateShadow({renderer,scene,camera});if(calls!==1)throw Error('shadow cascade not submitted');}
    finally{node.renderShadow=original;}
    await drain('v7-shadow-cascade-'+i);check();
    emit('v7-shadow-cascade-'+i+'-completed');
  }
}
export async function stageV7OriginalFrame({renderer,scenePass,renderPipeline,THREE,sunShadowNode=null,check,drain,emit}){
  if(THREE.REVISION!=='187')throw Error('staged renderer requires pinned r187');
  check();
  const before={tone:renderer.toneMapping,space:renderer.outputColorSpace,xr:renderer.xr.enabled,
    target:renderer.getRenderTarget(),mrt:renderer.getMRT()};
  const original=scenePass.updateBefore;
  if(typeof original!=='function'||typeof scenePass.setup!=='function'||before.target!==null||before.mrt!==null)
    throw Error('unexpected staged render state');
  const size=renderer.getDrawingBufferSize(new THREE.Vector2());
  const camera=scenePass.camera;
  if(size.x<=64||size.y<=64)throw Error('staged drawable not full size');
  // Same configuration as PassNode.setup in pinned r187; no copied shader.
  scenePass.setup({renderer});
  const shadow=sunShadowNode?.shadow;
  const shadowFlags=shadow?[shadow.autoUpdate,shadow.needsUpdate]:null;
  let shadowComplete=false;
  try{
    renderer.toneMapping=THREE.NoToneMapping;
    renderer.outputColorSpace=THREE.ColorManagement.workingColorSpace;
    renderer.xr.enabled=false;
    if(sunShadowNode){
      if(shadow.autoUpdate||shadow.needsUpdate){
        await stageV7SunShadow({node:sunShadowNode,renderer,scene:scenePass.scene,camera,check,drain,emit});
        shadowComplete=true;
      }
      // Both original cascades have completed (or the original policy keeps the atlas).
      // Avoid only the duplicate shadow refresh during this exact scene submission.
      shadow.autoUpdate=false;shadow.needsUpdate=false;
    }
    check();
    emit('v7-staged-scene-mrt-begin');
    original.call(scenePass,{renderer});
  }finally{
    if(shadowFlags){shadow.autoUpdate=shadowFlags[0];shadow.needsUpdate=shadowComplete?false:shadowFlags[1];}
    renderer.setRenderTarget(before.target);renderer.setMRT(before.mrt);
    renderer.xr.enabled=before.xr;renderer.toneMapping=before.tone;renderer.outputColorSpace=before.space;
  }
  await drain('v7-scene-mrt');check();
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
}
