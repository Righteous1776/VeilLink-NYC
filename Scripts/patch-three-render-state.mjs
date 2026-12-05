// Exact r187 bundle patch: restore state on exceptional exits, not a GPU recovery.
// Refuse unexpected source changes rather than modifying unrelated functions.
export function patchThreeRenderState(source) {
  function replaceOnce(a,b) {
    const i=source.indexOf(a);
    if(i<0 || source.indexOf(a,i+a.length)>=0)throw Error('r187 render-state anchor missing/ambiguous: '+a.slice(0,120));
    source=source.slice(0,i)+b+source.slice(i+a.length);
  }
  // SSR and Bloom independently save renderer state. The original success
  // path restores state; exceptions skipped it. Keep the original operations.
  for(const [state,first] of [['_rendererState2','      const ssrRenderTarget = this._ssrRenderTarget;'],['_rendererState3','      const size = renderer.getDrawingBufferSize(_size4);']]) {
    const save='      '+state+' = RendererUtils.resetRendererState(renderer, '+state+');\n'+first;
    replaceOnce(save,save.replace('\n'+first,'\n      let nycFailed = false;\n      try {\n'+first));
    const restore='      RendererUtils.restoreRendererState(renderer, '+state+');\n    }';
    replaceOnce(restore,'      } catch (error) { nycFailed = true; throw error; } finally {\n        try { RendererUtils.restoreRendererState(renderer, '+state+'); } catch (cleanup) {\n          try { globalThis.__NYC_DIAGNOSTIC__?.("render-state-cleanup-error", { pass: "'+state+'", message: String(cleanup) }); } catch {}\n          if (!nycFailed) throw cleanup;\n        }\n      }\n    }');
  }
  // The shared shadow material uses source-specific position/color/depth nodes.
  // Restore its saved fields and renderer current-source reference even if draw throws.
  replaceOnce('      const previousSourceMaterial = this._currentSourceMaterial;\n      object.onBeforeRender(this, scene, camera, geometry, material, group);\n      if (material.allowOverride === true && scene.overrideMaterial !== null) {',
    '      const previousSourceMaterial = this._currentSourceMaterial;\n      let savedOverrideMaterial, nycFailed = false;\n      object.onBeforeRender(this, scene, camera, geometry, material, group);\n      try {\n      if (material.allowOverride === true && scene.overrideMaterial !== null) {');
  replaceOnce('        const overrideMaterial = scene.overrideMaterial;\n        materialOverride = true;',
    '        const overrideMaterial = scene.overrideMaterial;\n        savedOverrideMaterial = overrideMaterial;\n        materialOverride = true;');
  replaceOnce('        material.side = BackSide;\n        this._handleObjectFunction(object, material, scene, camera, lightsNode, group, clippingContext, "backSide");\n        material.side = FrontSide;\n        this._handleObjectFunction(object, material, scene, camera, lightsNode, group, clippingContext, passId);\n        material.side = DoubleSide;',
    '        try {\n          material.side = BackSide;\n          this._handleObjectFunction(object, material, scene, camera, lightsNode, group, clippingContext, "backSide");\n          material.side = FrontSide;\n          this._handleObjectFunction(object, material, scene, camera, lightsNode, group, clippingContext, passId);\n        } finally { material.side = DoubleSide; }');
  const originalRestore='      if (materialOverride) {\n        scene.overrideMaterial.colorNode = materialColorNode;\n        scene.overrideMaterial.depthNode = materialDepthNode;\n        scene.overrideMaterial.positionNode = materialPositionNode;\n        scene.overrideMaterial.side = materialSide;\n        scene.overrideMaterial.displacementMap = materialDisplacementMap;\n        scene.overrideMaterial.displacementScale = materialDisplacementScale;\n        scene.overrideMaterial.displacementBias = materialDisplacementBias;\n      }\n      this._currentSourceMaterial = previousSourceMaterial;';
  replaceOnce(originalRestore,'      } catch (error) { nycFailed = true; throw error; } finally {\n        try {\n'+originalRestore.replaceAll('scene.overrideMaterial.','savedOverrideMaterial.')+'\n        } catch (cleanup) {\n          try { globalThis.__NYC_DIAGNOSTIC__?.("render-state-cleanup-error", {pass:"override-material",message:String(cleanup)}); } catch {}\n          if (!nycFailed) throw cleanup;\n        } finally { this._currentSourceMaterial = previousSourceMaterial; }\n      }');
  // The shadow atlas also owns scene name, camera layers and render dispatch.
  // Restore the outer scope even when one cascade or VSM render fails.
  replaceOnce('      _rendererState = resetRendererAndSceneState(renderer, scene, _rendererState);\n      scene.overrideMaterial = this.getShadowMaterial();',
    '      _rendererState = resetRendererAndSceneState(renderer, scene, _rendererState);\n      const currentMatrixWorldAutoUpdate = scene.matrixWorldAutoUpdate;\n      const savedSceneName = scene.name;\n      let nycFailed = false;\n      try {\n      scene.overrideMaterial = this.getShadowMaterial();');
  replaceOnce('      const currentMatrixWorldAutoUpdate = scene.matrixWorldAutoUpdate;\n      scene.matrixWorldAutoUpdate = false;\n      this.renderShadow(frame);',
    '      scene.matrixWorldAutoUpdate = false;\n      this.renderShadow(frame);');
  replaceOnce('      shadow2.camera.layers.mask = _shadowCameraLayer;\n      restoreRendererAndSceneState(renderer, scene, _rendererState);',
    '      } catch (error) { nycFailed = true; throw error; } finally {\n        let cleanupFailed = false, firstCleanup;\n        for (const restore of [() => { scene.matrixWorldAutoUpdate = currentMatrixWorldAutoUpdate; }, () => { scene.name = savedSceneName; }, () => renderer.setRenderObjectFunction(currentRenderObjectFunction), () => { shadow2.camera.layers.mask = _shadowCameraLayer; }, () => restoreRendererAndSceneState(renderer, scene, _rendererState)]) {\n          try { restore(); } catch (cleanup) {\n            if (!cleanupFailed) firstCleanup = cleanup; cleanupFailed = true;\n            try { globalThis.__NYC_DIAGNOSTIC__?.("render-state-cleanup-error", {pass:"shadow",message:String(cleanup)}); } catch {}\n          }\n        }\n        if (cleanupFailed && !nycFailed) throw firstCleanup;\n      }');
  // Capture the exact SunShadowNode created by the scene shader graph. Opt-in
  // only; all ordinary renderers retain the original shadow implementation.
  replaceOnce('      this.shadowMap = shadowMap;\n      shadow2.map = shadowMap;\n      this._atlasSize.set(shadowMap.width, shadowMap.height);',
    '      this.shadowMap = shadowMap;\n      shadow2.map = shadowMap;\n      this._atlasSize.set(shadowMap.width, shadowMap.height);\n      shadow2.__NYC_V7_CAPTURE__?.(this);');
  return source;
}
