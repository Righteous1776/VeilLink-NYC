// r187 exact-bundle patch, limited to adding an opt-in cooperative PMREM method.
// The original implementation, sample counts, cube dimensions, mip levels and
// desktop synchronous path are deliberately untouched. Fail closed on drift.
export function patchThreePMREM(source) {
  function once(needle) {
    const at=source.indexOf(needle);
    if(at<0 || source.indexOf(needle,at+needle.length)>=0) throw Error('r187 PMREM anchor missing or ambiguous: '+needle);
    return at;
  }
  const start=once('    _applyPMREM(pmremTarget) {');
  const end=source.indexOf('\n    }\n',start);
  if(end<0)throw Error('r187 PMREM method end missing');
  const sync=source.slice(start,end+6);
  const calls=sync.match(/this\._renderCube\(pmremTarget, lod, this\._(?:integration|ggx)Material\);/g);
  if(calls?.length!==2 || !sync.includes('for (let lod = 0; lod <= maxLod; lod++)'))throw Error('r187 PMREM algorithm changed');
  const asyncFilter=sync.replace('_applyPMREM(pmremTarget)', 'async _applyPMREMCooperative(pmremTarget, checkpoint)')
    .replace(/this\._renderCube\(pmremTarget, lod, (this\._(?:integration|ggx)Material)\);/g,
      'await this._renderCubeCooperative(pmremTarget, lod, $1, checkpoint);');
  const newMethods = `
    async fromSceneCooperative(scene, checkpoint, near = 0.1, far = 100, options = {}) {
      const renderer = this._renderer;
      const { size = 256, position, renderTarget = null } = options;
      this._setSize(size);
      if (!renderer.hasInitialized()) throw Error('PMREM renderer not initialized');
      const target = renderTarget || this._allocateTarget();
      const source = this._getSourceTarget(true);
      const saved = [renderer.autoClear, renderer.autoClearColor, renderer.autoClearDepth, renderer.autoClearStencil, scene.background];
      try {
        renderer.autoClear = renderer.autoClearColor = renderer.autoClearDepth = renderer.autoClearStencil = true;
        if (scene.background === null) scene.background = renderer.getClearColor(new Color());
        const camera = new CubeCamera(near, far, source);
        if (position) camera.position.copy(position);
        await this._updateCubeCooperative(camera, scene, 'capture', checkpoint);
        [renderer.autoClear, renderer.autoClearColor, renderer.autoClearDepth, renderer.autoClearStencil, scene.background] = saved;
        await this._applyPMREMCooperative(target, checkpoint);
        return target;
      } catch (error) {
        if (!renderTarget) target.dispose();
        throw error;
      } finally {
        [renderer.autoClear, renderer.autoClearColor, renderer.autoClearDepth, renderer.autoClearStencil, scene.background] = saved;
      }
    }
    async _renderCubeCooperative(target, lod, material, checkpoint) {
      const camera = this._cubeCamera;
      this._boxMesh.material = material;
      camera.renderTarget = target;
      camera.activeMipmapLevel = lod;
      await this._updateCubeCooperative(camera, this._boxMesh, 'filter', checkpoint);
    }
    async _updateCubeCooperative(camera, scene, phase, checkpoint) {
      const renderer = this._renderer;
      const {renderTarget, activeMipmapLevel} = camera;
      if (camera.parent === null) camera.updateMatrixWorld();
      if (camera.coordinateSystem !== renderer.coordinateSystem) {
        camera.coordinateSystem = renderer.coordinateSystem;
        camera.updateCoordinateSystem();
      }
      const saved = [renderer.getRenderTarget(), renderer.getActiveCubeFace(), renderer.getActiveMipmapLevel()];
      const savedXR = renderer.xr.enabled;
      const mip = renderTarget.texture.mipmapsAutoUpdate;
      const oldScissor = renderTarget.scissor.clone();
      const oldScissorTest = renderTarget.scissorTest;
      const edge = Math.max(1, renderTarget.width >> activeMipmapLevel);
      // WebGL uses actual target scissor, while WebGPU retains face granularity.
      // Full camera/viewport remains unchanged: every original texel is rendered.
      const requested = Number(checkpoint.tileSize) || edge;
      const tile = renderer.backend.isWebGPUBackend ? edge : Math.max(16, Math.min(edge, requested));
      renderer.xr.enabled = false;
      try {
        for (let face = 0; face < 6; face++) {
          renderer.setRenderTarget(renderTarget, face, activeMipmapLevel);
          for (let y = 0; y < edge; y += tile) {
            for (let x = 0; x < edge; x += tile) {
              const w = Math.min(tile, edge - x), h = Math.min(tile, edge - y);
              const last = x + w === edge && y + h === edge;
              renderTarget.texture.mipmapsAutoUpdate = face === 5 && last ? mip : false;
              // r187 shifts scissor width/height by active mip, but not x/y.
              renderTarget.scissor.set(x, y, w << activeMipmapLevel, h << activeMipmapLevel);
              renderTarget.scissorTest = tile < edge;
              await checkpoint(phase, activeMipmapLevel, face, 'before', {x,y,w,h});
              if (renderer.reversedDepthBuffer && renderer.autoClear === false) renderer.clearDepth();
              renderer.render(scene, camera.children[face]);
              await checkpoint(phase, activeMipmapLevel, face, 'after', {x,y,w,h});
            }
          }
        }
        renderTarget.texture.needsPMREMUpdate = true;
      } finally {
        renderTarget.texture.mipmapsAutoUpdate = mip;
        renderTarget.scissor.copy(oldScissor);
        renderTarget.scissorTest = oldScissorTest;
        renderer.setRenderTarget(...saved);
        renderer.xr.enabled = savedXR;
      }
    }
`;
  // Exact generated r187 names are verified here as well.
  once('var PMREMGenerator = class _PMREMGenerator');
  if (!source.includes('var CubeCamera = class') || !source.includes('var Color = class')) throw Error('r187 cube/color symbols changed');
  return source.slice(0,start)+newMethods+'\n'+asyncFilter+'\n'+source.slice(start);
}
