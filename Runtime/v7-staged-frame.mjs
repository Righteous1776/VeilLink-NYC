// r187-specific startup scheduling. No compatibility renderer, no lower
// resolution. Match RenderPipeline.render's tone/output/XR state, use the
// original PassNode setup/update, then skip ONLY the duplicate scene update
// during the same original graph draw. All effects and MRT stay intact.
// Every actual framebuffer proof still happens in V7LiveFrames.finish.
// Use the original r187 ShadowNode.updateShadow state/override-material path.
// Only split its SunShadowNode.renderShadow atlas loop into two submissions.
// Never downscale the atlas, clear the second cascade, or accept partial proof.
// PCF shadow atlas only: original dispatcher, stable caster ordering, no
// omitted objects or reduced resolution. Each pass accumulates depth into
// the same attachment; clear ONCE, and fence before the next batch.
export async function stageV7SunShadow({node,renderer,scene,camera,check,drain,emit,batchSize=0}){
  const shadow=node?.shadow,atlas=node?.shadowMap;
  if(!shadow || !atlas || shadow.map!==atlas || shadow.getViewportCount()!==2 ||
     typeof node.updateShadow!=='function' || typeof node.renderShadow!=='function')
    throw Error('V7 original two-cascade shadow unavailable');
  if(batchSize && (!Number.isSafeInteger(batchSize)||batchSize<1||
     typeof renderer.getRenderObjectFunction!=='function'||typeof renderer.setRenderObjectFunction!=='function'||
     (atlas.samples??0)!==0))throw Error('unsupported shadow batch contract');
  const original=node.renderShadow;
  scene.updateMatrixWorld(true);
  if(camera.parent===null)camera.updateMatrixWorld(true);
  const tileWidth=shadow.mapSize.width,tileHeight=shadow.mapSize.height;
  const extents=shadow.getFrameExtents(),width=tileWidth*extents.x,height=tileHeight*extents.y;
  for(let i=0;i<2;i++){
    check();emit('v7-shadow-cascade-'+i+'-begin');
    const expected=[];
    let offset=0,total=null;
    do{
      check();
      const first=offset===0;
      const batchLabel='v7-shadow-cascade-'+i+'-batch-'+Math.floor(offset/(batchSize||1));
      if(batchSize)emit(batchLabel+'-begin');
      let calls=0,seen=0,drawn=0;
      node.renderShadow=function(frame){
        if(++calls!==1 || frame.renderer!==renderer || frame.scene!==scene || frame.camera!==camera)throw Error('unexpected shadow frame');
        if(i===0&&first){shadow.updateMatrices(node.light,camera);atlas.setSize(width,height);node._atlasSize.set(width,height);}
        if(atlas.width!==width || atlas.height!==height || shadow.map!==atlas)throw Error('shadow atlas changed');
        const oldName=scene.name;
        try{
          scene.name='Shadow Map [ '+(node.light.name||'ID: '+node.light.id)+' ]';
          renderer.autoClear=false;
          if(i===0&&first)renderer.clear();
          const v=shadow.getViewport(i),shadowCamera=shadow.getCamera(i);
          atlas.viewport.set(tileWidth*v.x,atlas.height-tileHeight*(v.y+v.w),tileWidth*v.z,tileHeight*v.w);
          if(!batchSize){renderer.render(scene,shadowCamera);return;}
          const dispatch=renderer.getRenderObjectFunction();
          if(typeof dispatch!=='function')throw Error('original shadow dispatcher unavailable');
          renderer.setRenderObjectFunction(function(...args){
            const [object,drawScene,drawCamera,geometry,material,group,, ,passID]=args;
            if(drawScene!==scene||drawCamera!==shadowCamera)throw Error('nested shadow batch dispatch');
            // r187 PCF dispatcher ignores non-casters. VSM is not used by
            // NYC; the caller explicitly rejects it before batching.
            if(object.castShadow!==true)return;
            const index=seen++;
            const signature=[object,geometry,material,group?.start,group?.count,group?.materialIndex,passID];
            if(first)expected.push(signature);
            else if(!expected[index]||signature.some((value,j)=>value!==expected[index][j]))throw Error('shadow caster order changed within frame');
            if(index>=offset&&index<offset+batchSize){dispatch.apply(this,args);drawn++;}
          });
          try{renderer.render(scene,shadowCamera);}
          finally{renderer.setRenderObjectFunction(dispatch);}
        }finally{scene.name=oldName;}
      };
      try{node.updateShadow({renderer,scene,camera});if(calls!==1)throw Error('shadow batch not submitted');}
      finally{node.renderShadow=original;}
      if(batchSize){
        if(first)total=seen;
        if(seen!==total||drawn!==Math.min(batchSize,total-offset))throw Error('shadow caster coverage mismatch');
        await drain(batchLabel);check();emit(batchLabel+'-completed');
        offset+=drawn;
      }else{
        await drain('v7-shadow-cascade-'+i);check();break;
      }
    }while(offset<total);
    emit('v7-shadow-cascade-'+i+'-completed');
  }
}
export async function stageV7OriginalFrame({renderer,scenePass,renderPipeline,THREE,sunShadowNode=null,shadowBatchSize=0,check,drain,emit}){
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
        if(shadowBatchSize&&renderer.shadowMap?.type===THREE.VSMShadowMap&&THREE.VSMShadowMap!==undefined)throw Error('VSM shadow batching unsupported');
        await stageV7SunShadow({node:sunShadowNode,renderer,scene:scenePass.scene,camera,check,drain,emit,batchSize:shadowBatchSize});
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
