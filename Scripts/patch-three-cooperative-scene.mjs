// Opt-in WebGL2 first-scene scheduling for the exact generated Three r187.
// Clone the real renderer methods, do not change the synchronous path. Keep
// one render context, original sorted lists, MRT, depth, MSAA and all objects.
// Nested synchronous shadow draws remain unchanged; no fidelity claim until
// actual full-quality desktop and iOS evidence pass.
export function patchThreeCooperativeScene(source){
  const once=(needle)=>{
    const i=source.indexOf(needle);
    if(i<0||source.indexOf(needle,i+needle.length)>=0)throw Error('r187 cooperative anchor '+needle.slice(0,100));
    return i;
  };
  function extract(signature){
    const start=once('    '+signature+' {');
    const end=source.indexOf('\n    }\n',start);
    if(end<0)throw Error('r187 method end missing '+signature);
    return {start,method:source.slice(start,end+6)};
  }
  function edit(s,a,b){
    if(s.split(a).length!==2)throw Error('r187 cooperative body changed '+a.slice(0,100));
    return s.replace(a,b);
  }
  const scene=extract('_renderScene(scene, camera, useFrameBufferTarget = true)');
  let coop=edit(scene.method,'_renderScene(scene, camera, useFrameBufferTarget = true)','async _nycRenderSceneCooperative(scene, camera, checkpoint)');
  coop=edit(coop,'      if (this._isDeviceLost === true) return;','      if (this._isDeviceLost === true || !this.backend.isWebGLBackend || !this.__nycCooperativeFrame) throw Error("invalid cooperative scene");');
  coop=edit(coop,'      const frameBufferTarget = useFrameBufferTarget ? this._getFrameBufferTarget() : null;','      const frameBufferTarget = this._getFrameBufferTarget();\n      if (frameBufferTarget !== null || this.getRenderTarget() === null || this.getMRT() === null) throw Error("cooperative scene requires original MRT target");');
  coop=edit(coop,'      if (bundles.length > 0) this._renderBundles(bundles, sceneRef, lightsNode);','      if (bundles.length > 0) { this._renderBundles(bundles, sceneRef, lightsNode); await checkpoint("bundles", bundles.length); }');
  coop=edit(coop,'this._renderObjects(opaqueObjects, camera, sceneRef, lightsNode);','await this._nycRenderObjectsCooperative(opaqueObjects, camera, sceneRef, lightsNode, checkpoint);');
  coop=edit(coop,'this._renderTransparents(transparentObjects, transparentDoublePassObjects, camera, sceneRef, lightsNode);','await this._nycRenderTransparentsCooperative(transparentObjects, transparentDoublePassObjects, camera, sceneRef, lightsNode, checkpoint);');
  coop=edit(coop,'      this.backend.finishRender(renderContext);','      await checkpoint("scene-before-resolve", opaqueObjects.length + transparentObjects.length);\n      this.backend.finishRender(renderContext);');
  const object=extract('_renderObjects(renderList, camera, scene, lightsNode, passId = null)');
  let objects=edit(object.method,'_renderObjects(renderList, camera, scene, lightsNode, passId = null)','async _nycRenderObjectsCooperative(renderList, camera, scene, lightsNode, checkpoint, passId = null)');
  objects=edit(objects,'      for (let i = 0, il = renderList.length; i < il; i++) {','      let last = performance.now();\n      for (let i = 0, il = renderList.length; i < il; i++) {');
  objects=edit(objects,'        this._currentRenderObjectFunction(object, scene, camera, geometry, material, group, lightsNode, clippingContext, passId);','        this._currentRenderObjectFunction(object, scene, camera, geometry, material, group, lightsNode, clippingContext, passId);\n        if (i === 0 || (i + 1) % 64 === 0 || performance.now() - last >= 24) {\n          await checkpoint(passId || "scene-objects", i + 1, object.name || object.type);\n          last = performance.now();\n        }');
  const transparent=extract('_renderTransparents(renderList, doublePassList, camera, scene, lightsNode)');
  const trans=edit(transparent.method,'_renderTransparents(renderList, doublePassList, camera, scene, lightsNode)','async _nycRenderTransparentsCooperative(renderList, doublePassList, camera, scene, lightsNode, checkpoint)')
    .replace('      if (doublePassList.length > 0) {','      const sides = new Map(doublePassList.map(({material}) => [material, material.side]));\n      try {\n      if (doublePassList.length > 0) {')
    .replace('this._renderObjects(doublePassList, camera, scene, lightsNode, "backSide");','await this._nycRenderObjectsCooperative(doublePassList, camera, scene, lightsNode, checkpoint, "backSide");')
    .replaceAll('this._renderObjects(renderList, camera, scene, lightsNode);','await this._nycRenderObjectsCooperative(renderList, camera, scene, lightsNode, checkpoint);')
    .replace(/\n    }$/,'\n      } finally { for (const [material, side] of sides) material.side = side; }\n    }');
  if(trans.includes('this._renderObjects(')||!trans.includes('finally'))throw Error('r187 transparent drift');
  // PassNode original setup/update is copied, with the same target and state.
  const passStart=once('    updateBefore(frame) {\n      const { renderer } = frame;\n      const { scene } = this;');
  const passEnd=source.indexOf('\n    }\n',passStart);
  if(passEnd<0)throw Error('r187 PassNode method missing');
  let pass=source.slice(passStart,passEnd+6);
  pass=edit(pass,'updateBefore(frame)','async _nycUpdateBeforeCooperative(frame, checkpoint)');
  pass=edit(pass,'      this._cameraNear.value = camera.near;','      const currentSceneName = scene.name;\n      try {\n      this._cameraNear.value = camera.near;');
  pass=edit(pass,'      const currentSceneName = scene.name;\n      scene.name = this.name ? this.name : scene.name;\n      renderer.render(scene, camera);','      scene.name = this.name ? this.name : scene.name;\n      await renderer._nycRenderSceneCooperative(scene, camera, checkpoint);\n      } finally {');
  pass=edit(pass,'      camera.layers.mask = currentMask;','      camera.layers.mask = currentMask;\n      }');
  // Freeze Three's own RAF frameId/info resets, not only user simulation.
  const raf='        this._requestId = this._context.requestAnimationFrame(update);\n        if (this.renderer._inspector.isRunning) {';
  once(raf);
  source=source.replace(raf,'        this._requestId = this._context.requestAnimationFrame(update);\n        if (this.renderer.__nycCooperativeFrame === true) return;\n        if (this.renderer._inspector.isRunning) {');
  // Insert by original method text, independent of offsets after RAF edit.
  for(const [original,clone] of [[scene.method,coop+'\n'+objects+'\n'+trans],[source.slice(source.indexOf('    updateBefore(frame) {\n      const { renderer } = frame;\n      const { scene } = this;'),source.indexOf('\n    }\n',source.indexOf('    updateBefore(frame) {\n      const { renderer } = frame;\n      const { scene } = this;'))+6),pass]]){
    once(original);source=source.replace(original,original+'\n'+clone);
  }
  return source;
}
