import * as THREE from 'three/webgpu';
// V7-only free symbols are injected by the offline esbuild entry, never imported
// by the original GitHub Pages browser module graph.
import { pass, mrt, output, normalView, positionView, metalness, roughness, vec2, smoothstep } from 'three/tsl';
import { ssr } from 'three/addons/tsl/display/SSRNode.js';
import { createPostProcessing } from './post-processing.js';
import { ClusteredLighting } from 'three/addons/lighting/ClusteredLighting.js';
import { getLocationLabel, isTypingInField, ROADS, NYC_LANDMARKS, TELEPORT_LOCATIONS } from './city-config.js';
import { buildCityGrid } from './city-grid.js';
import { buildBoroughs } from './boroughs.js';
import { buildLandmarks } from './landmarks.js';
import { buildCityBlocks } from './buildings.js';
import { buildStreetDetails } from './street-details.js';
import { createTrafficSystem, createHighwayTraffic } from './traffic.js';
import { buildRoadPaint } from './road-paint.js';
import { ThirdPersonControllerManager } from './controllers.js';
import { TouchControls } from './touch-controls.js';
import { installNativeGameHost } from './native-game-contract.js';
import { GamepadControls } from './gamepad-controls.js';
import { CameraSystem, CAMERA_PRESETS } from './cameras.js';
import { LightingSystem } from './lighting.js';
import { NYCMapSystem } from './nyc-map.js';
import { setupSceneCulling, updateSceneCulling } from './scene-culling.js';
import { CityAudioSystem } from './audio-system.js';

// js/main.js
// Main entry point for New York City (Midtown Manhattan) in Three.js WebGPURenderer & TSL (three.js dev, see index.html)

let bootStage = 'script-loaded';
let bootFailure = false;
const diagnostic = (event, detail) => { try { globalThis.__NYC_DIAGNOSTIC__?.(event, detail); } catch {} };
function reportStage(stage, evidence = {}) {
  if (bootFailure) return;
  bootStage = stage;
  try {
    globalThis.webkit?.messageHandlers?.veillinkGame?.postMessage({
      protocol: 1, type: 'nyc.stage', stage, ...evidence
    });
  } catch { /* Standalone browser mode has no iOS bridge. */ }
}
function showBootFailure(error) {
  if (bootFailure) return;
  bootFailure = true;
  const message = String(error?.message || error || 'Unknown GPU error').slice(0, 340);
  diagnostic('engine-failure', { stage: bootStage, name: error?.name, message, stack: error?.stack });
  console.error('[NYC runtime failure]', bootStage, error);
  try {
    globalThis.webkit?.messageHandlers?.veillinkGame?.postMessage({
      protocol: 1, type: 'nyc.failure', stage: bootStage, detail: message
    });
  } catch { /* Standalone browser mode. */ }
  const overlay = document.getElementById('loading-overlay');
  overlay?.classList.remove('hidden');
  const status = document.getElementById('loading-status');
  if (status) {
    status.textContent = '城市画面启动失败 · ' + bootStage + ' · ' + message;
    status.style.maxWidth = 'min(90vw, 580px)';
    status.style.color = '#fff';
    status.style.lineHeight = '1.6';
  }
  const holder = overlay?.querySelector('.loader');
  if (holder && !document.getElementById('nyc-retry-safe')) {
    const retry = document.createElement('button');
    retry.id = 'nyc-retry-safe';
    retry.type = 'button';
    retry.textContent = '使用兼容渲染重试';
    retry.style.cssText = 'margin-top:18px;padding:12px 18px;border-radius:12px;background:#ffc21a;color:#17140a;font-weight:700;min-height:44px';
    retry.addEventListener('click', () => {
      try {
        sessionStorage.setItem('nyc-force-webgl2', '1');
        sessionStorage.setItem('nyc-direct-render', '1');
      } catch {}
      // The location hash also works when file:// storage is unavailable.
      window.location.hash = 'nyc-webgl2';
      window.location.reload();
    });
    holder.appendChild(retry);
  }
}
window.addEventListener('error', event => { if (event.error) showBootFailure(event.error); });
window.addEventListener('unhandledrejection', event => { if (event.reason) showBootFailure(event.reason); });

// A WebGL fence lets WebKit drain each cube face without changing PMREM quality.
// Do not call gl.finish(), retry a lost context, or treat a null fence as success.
async function waitForWebGLFace(gl, checkpoint, label, timeoutMs = 25000) {
  const check = () => { if(gl.isContextLost())throw Error('WebGL context lost at '+label); };
  check();
  const fence=gl.fenceSync(gl.SYNC_GPU_COMMANDS_COMPLETE,0);
  if (!fence) throw Error('WebGL fence allocation failed at '+label+'; glError='+gl.getError()+'; contextLost='+gl.isContextLost());
  try {
    gl.flush();
    const start=performance.now();
    for (;;) {
      check();
      const result=gl.clientWaitSync(fence,0,0);
      if (result===gl.ALREADY_SIGNALED || result===gl.CONDITION_SATISFIED) break;
      if (result===gl.WAIT_FAILED)throw Error('WebGL fence wait failed at '+label);
      if (performance.now()-start>timeoutMs)throw Error('WebGL GPU face timed out at '+label);
      await checkpoint();
    }
  } finally { gl.deleteSync(fence); }
  check();
}

// The iOS renderer has one exclusive GPU maintenance lane. Latest request
// wins while a bake is in progress; a failure closes the lane permanently.
class GPUWorkGate {
  constructor(run, failed) {
    this.run = run;
    this.failed = failed;
    this.pending = null;
    this.busy = false;
    this.closed = false;
    this.paused = false;
    this.task = Promise.resolve();
  }
  request(value) {
    if (this.closed) return this.task;
    this.pending = value;
    return this.pump();
  }
  setPaused(paused) {
    this.paused = paused;
    if (!paused) return this.pump();
    return this.task;
  }
  close() { this.closed = true; this.pending = null; }
  pump() {
    if (this.busy || this.closed || this.paused || this.pending === null) return this.task;
    this.busy = true;
    this.task = (async () => {
      try {
        while (!this.closed && !this.paused && this.pending !== null) {
          const value = this.pending;
          this.pending = null;
          await this.run(value);
        }
      } catch (error) {
        this.close();
        this.failed(error);
      } finally { this.busy = false; }
    })();
    return this.task;
  }
}

// One submitted frame at a time, independent of display refresh. Thermal policy
// changes presentation frequency, never texture size, geometry or material graph.
class MobileFrameGovernor {
  constructor(maximumFPS = 60) {
    this.maximumFPS = Math.max(30, Math.min(120, Number(maximumFPS) || 60));
    this.thermal = 0;
    this.lowPower = false;
    this.active = true;
    this.pending = false;
    this.closed = false;
    this.lastSubmit = -Infinity;
    this.skipped = 0;
    this.completed = 0;
  }
  update(state) {
    if (Number.isInteger(state.thermal)) this.thermal = Math.max(0, Math.min(3, state.thermal));
    if (typeof state.lowPower === 'boolean') this.lowPower = state.lowPower;
    if (typeof state.active === 'boolean') this.active = state.active;
  }
  get targetFPS() {
    return Math.min(this.maximumFPS, this.thermal >= 2 || this.lowPower ? 30 : this.thermal === 1 ? 60 : this.maximumFPS);
  }
  admit(now) {
    if (this.closed || !this.active || this.pending || now - this.lastSubmit < 1000 / this.targetFPS - 0.5) {
      this.skipped++;
      return false;
    }
    this.lastSubmit = now;
    return true;
  }
  track(work, failed) {
    if (this.closed || this.pending) throw Error('overlapping GPU frame');
    this.pending = true;
    return Promise.resolve(work).then(() => { this.completed++; }, error => {
      this.closed = true;
      failed(error);
    }).finally(() => { this.pending = false; });
  }
  close() { this.closed = true; }
}

// Use the actual initial camera frustum and existing LOD/culling decisions.
// Group only matching shader/geometry layouts, never alter the world meshes.
function firstFramePipelineKey(object) {
  const geometry=object.geometry;
  const attrs=Object.entries(geometry?.attributes || {}).sort(([a],[b])=>a.localeCompare(b))
    .map(([name,a])=>[name,a.itemSize,a.normalized,a.isInstancedBufferAttribute===true,a.array?.constructor?.name].join(':')).join('|');
  const materials=Array.isArray(object.material)?object.material:[object.material];
  return [object.type, object.isInstancedMesh===true, object.instanceColor!==null && !!object.instanceColor,
    object.isSkinnedMesh===true, object.castShadow===true, object.receiveShadow===true,
    geometry?.index?.array?.constructor?.name || '-', attrs,
    JSON.stringify(Object.keys(geometry?.morphAttributes||{}).sort()),
    materials.map(m=>m?.uuid || '-').join(','),JSON.stringify((geometry?.groups||[]).map(g=>g.materialIndex))].join(';');
}

function classifyGPUFailure(gl,error) {
  if(gl?.isContextLost())return 'context-lost';
  if(error?.nycGPUAllocationFailure)return 'allocation-failed';
  return 'render-error';
}

// Track the last object and shader source length without logging shader bodies.
// The backend instrumentation preserves the original functions and arguments.
// The loading overlay is still visible. Keep the actual scene, effects, AA and
// shader graph unchanged; only the disposable startup viewport is compact.
async function withStartupViewport(renderer, vector, work, emit) {
  const size=renderer.getSize(vector);
  const width=size.x,height=size.y;
  if(!Number.isFinite(width)||!Number.isFinite(height)||width<2||height<2)throw Error('Invalid startup viewport');
  const probeWidth=64,probeHeight=64; // five bloom mip levels still have >= 2 pixels
  emit('startup-probe-viewport',{width:probeWidth,height:probeHeight,finalWidth:width,finalHeight:height});
  renderer.setSize(probeWidth,probeHeight,false);
  try{return await work();}
  finally{
    renderer.setSize(width,height,false);
    emit('startup-viewport-restored',{width,height});
  }
}

function instrumentWebGLStartup(renderer, emit) {
  const backend=renderer.backend,gl=backend.gl;
  if(!gl)return ()=>null;
  let recent=null, programs=0, lastReport=0, startup=true;
  const isPostPass = object => /^(SSR \[|Bloom \[|Render Pipeline)/.test(object?.name||'');
  const state=backend.state;
  if(typeof state?.drawBuffers==='function') {
    const drawBuffers=state.drawBuffers;
    state.drawBuffers=function(context,framebuffer){
      if(context?.textures !== null && framebuffer==null){
        const detail={width:context?.width,height:context?.height,attachments:context?.textures?.length,object:recent,contextLost:gl.isContextLost(),glError:gl.getError()};
        emit('gpu-framebuffer-allocation-failure',detail);
        const error=Error('WebGL framebuffer allocation failed '+JSON.stringify(detail));
        error.nycGPUAllocationFailure=true;
        throw error;
      }
      return drawBuffers.call(this,context,framebuffer);
    };
  }
  const create=backend.createProgram;
  backend.createProgram=function(program){
    const detail={stage:program.stage,sourceLength:program.code?.length??0,object:recent,programs:++programs};
    if(gl.isContextLost()){
      emit('gpu-program-failure',{...detail,contextLost:true,reason:'context-lost-before-create'});
      const error=Error('WebGL context lost before shader allocation');
      error.nycGPUAllocationFailure=true;
      throw error;
    }
    const precise=startup&&isPostPass(recent);
    if(precise)emit('gpu-program-begin',detail);
    const started=performance.now();
    try{
      const result=create.call(this,program);
      if(gl.isContextLost())throw Error('WebGL context lost during shader allocation');
      if(precise)emit('gpu-program-end',{...detail,elapsedMs:Math.round(performance.now()-started)});
      if(programs===1 || programs-lastReport>=16){emit('gpu-program-progress',detail);lastReport=programs;}
      return result;
    }catch(error){
      error.nycGPUAllocationFailure=gl.isContextLost() || /WebGLShader|createShader|createProgram/i.test(String(error?.message));
      emit('gpu-program-failure',{...detail,contextLost:gl.isContextLost(),message:String(error?.message||error)});
      throw error;
    }
  };
  for(const key of ['_renderObjectDirect','_createObjectPipeline']){
    const original=renderer[key];
    renderer[key]=function(object,material,...rest){
      recent={name:object?.name||object?.type||'unknown',material:material?.name||material?.type||'unknown',
        geometry:object?.geometry?.uuid,attributes:Object.keys(object?.geometry?.attributes||{}),
        instances:object?.isInstancedMesh?object.count:null};
      const precise=startup&&key==='_renderObjectDirect'&&isPostPass(object);
      const detail=recent;
      if(precise)emit('gpu-postpass-begin',detail);
      try{
        const result=original.call(this,object,material,...rest);
        if(precise)emit('gpu-postpass-end',detail);
        return result;
      }catch(error){
        if(precise)emit('gpu-postpass-failure',{...detail,message:String(error?.message||error),contextLost:gl.isContextLost()});
        throw error;
      }
    };
  }
  const current=()=>recent;
  current.finishStartup=()=>{startup=false;};
  return current;
}

async function initApp() {
  reportStage('engine-started');
  const container = document.getElementById('canvas-container');
  const loadingOverlay = document.getElementById('loading-overlay');
  const loadingStatus = document.getElementById('loading-status');
  const loadingTrack = loadingOverlay ? loadingOverlay.querySelector('.loader-track') : null;
  const loadingFill = document.getElementById('loading-progress');
  // The loading bar sweeps while the city is being built (the main thread is busy) and fills as the shaders compile
  const setLoadingProgress = (p) => {
    if (!loadingFill) return;
    if (loadingTrack) loadingTrack.classList.remove('is-indeterminate');
    loadingFill.style.transform = `scaleX(${Math.min(1, Math.max(0, p))})`;
  };

  if (loadingStatus) {
    loadingStatus.textContent = `Initializing Three.js r${THREE.REVISION} WebGPURenderer & TSL Shaders...`;
  }

  // 1. iOS 26 / iPhone 13 Pro: prefer WebGPU when an actual WebGPU adapter
  // exists in WKWebView. Safari support alone does not prove availability.
  // Keep the complete original TSL / MRT / SSR / bloom graph for this backend.
  const isIOS26 = Number(globalThis.__NYC_IOS_MAJOR__) >= 26;
  const platform = globalThis.__NYC_PLATFORM__ || null;
  const v7Scope = globalThis.__NYC_V7_SCOPE__ || null;
  const assertBootCurrent=()=>{if(v7Scope&&(window.__NYC_V7_BOOT_CANCELLED__||document.hidden))throw Error('V7 startup retired');};
  assertBootCurrent();
  if(v7Scope && (!isIOS26 || platform?.schema!==1)) throw Error('V7 debug host requires iOS 26 native profile');
  let v7Frames = null;
  let v7Resources = null;
  let v7Input = !v7Scope;
  let v7ShadowPrimed=false;
  const v7Intents=v7Scope?new FrameMutationQueue():null;
  const v7Telemetry=v7Scope?new FrameTelemetry():null;
  const deferV7Mutation=(kind,action)=>{
    if(!v7Frames)return false;
    if(!v7Input)return true;
    if(!v7Frames.queue.current&&!frameGovernor?.pending)return false;
    if(!v7Intents.enqueue(kind,action))diagnostic('gpu-intent-overflow',{kind});
    return true;
  };
  if(v7Scope) for(const type of ['keydown','keyup']) window.addEventListener(type,e=>{if(!v7Input){e.preventDefault();e.stopImmediatePropagation();}},true);
  const mobileScheduler = isIOS26 && platform?.schema === 1;
  diagnostic('platform-policy', { platform, mobileScheduler, quality: 'original' });
  const frameGovernor = mobileScheduler ? new MobileFrameGovernor(platform.maximumFPS) : null;
  let runtimeState = { active: true, thermal: platform?.thermalState ?? 0, lowPower: platform?.lowPowerMode ?? false };
  frameGovernor?.update(runtimeState);
  window.addEventListener('nyc-native-runtime-state', event => {
    runtimeState = { ...runtimeState, ...event.detail };
    frameGovernor?.update(runtimeState);
    diagnostic('runtime-state', { ...runtimeState, targetFPS: frameGovernor?.targetFPS ?? null });
  });
  if (isIOS26) document.body.classList.add('ios26-game');
  let forceWebGL2 = Boolean(globalThis.__NYC_FORCE_WEBGL2__) ||
    Boolean(globalThis.__NYC_RETRY_WEBGL2__) ||
    !('gpu' in navigator);
  let requestedDirectRender = Boolean(globalThis.__NYC_SAFE_WEBGL__);
  try {
    forceWebGL2 ||= sessionStorage.getItem('nyc-force-webgl2') === '1';
    requestedDirectRender ||= sessionStorage.getItem('nyc-direct-render') === '1';
  } catch { /* Local file storage may be unavailable in WKWebView. */ }
  forceWebGL2 ||= window.location.hash === '#nyc-webgl2';
  // Explicit debug host selects full-quality WebGL2, never compatibility-direct.
  if(v7Scope){forceWebGL2=true;requestedDirectRender=false;}
  if (isIOS26 && !forceWebGL2) {
    reportStage('ios26-webgpu-adapter-probe');
    try {
      const adapter = await navigator.gpu.requestAdapter({ powerPreference: 'high-performance' });
      if (!adapter) {
        forceWebGL2 = true;
        reportStage('ios26-webgpu-no-adapter-webgl2');
      } else {
        reportStage('ios26-webgpu-adapter-available');
      }
    } catch (error) {
      console.warn('[NYC iOS26] WebGPU adapter unavailable; selecting WebGL2', error);
      forceWebGL2 = true;
      reportStage('ios26-webgpu-probe-error-webgl2');
    }
  }
  // The WebGL2 backend cannot assume EXT_clip_control support. Reverse-Z
  // could depth-reject the whole city and present a black framebuffer.
  const reverseDepth = !forceWebGL2;
  let useDirectRender = forceWebGL2 && requestedDirectRender;
  reportStage('renderer-creating-' + (forceWebGL2 ? 'webgl2' : 'webgpu'));
  const renderer = new THREE.WebGPURenderer({
    antialias: true,
    forceWebGL: forceWebGL2,
    powerPreference: 'high-performance',
    reversedDepthBuffer: reverseDepth
  });
  const priorDeviceLost = renderer.onDeviceLost.bind(renderer);
  renderer.onDeviceLost = info => {
    priorDeviceLost(info);
    frameGovernor?.close();
    diagnostic('renderer-device-lost', { api: info?.api, reason: info?.reason, message: info?.message, stage: bootStage });
    showBootFailure(Error('GPU device lost: ' + String(info?.message || info?.reason || 'unknown')));
  };
  renderer.setPixelRatio(1.0);
  // The native layout can still be settling while the renderer initializes.
  // Allocate the full canvas once synchronizeViewport has a measured size.
  if (isIOS26) renderer.setSize(1, 1);
  else renderer.setSize(window.innerWidth, window.innerHeight);
  renderer.shadowMap.enabled = true;
  renderer.lighting = new ClusteredLighting(256, 32, 28, 48);
  container.appendChild(renderer.domElement);
  renderer.domElement.addEventListener('webglcontextlost', event => {
    event.preventDefault();
    diagnostic('webgl-context-lost', { stage: bootStage, status: event.statusMessage || 'unknown' });
    showBootFailure(new Error('WebGL2 图形上下文丢失；可能与 GPU 内存或设备驱动有关。'));
  });

  // Start-up phase timings (logged once as "[init] ...") to keep load-time regressions traceable
  let initTimings = [];
  let initMark = performance.now();
  const markInit = (label) => {
    const now = performance.now();
    initTimings.push(`${label} ${Math.round(now - initMark)}ms`);
    initMark = now;
  };

  reportStage(forceWebGL2 ? 'renderer-initializing-webgl2' : 'renderer-initializing-webgpu');
  try {
    await renderer.init();
    assertBootCurrent();
  } catch (error) {
    if (isIOS26 && !forceWebGL2) {
      // A device/adapter creation failure must not strand the offline app.
      reportStage('ios26-webgpu-init-failed-webgl2-reload');
      console.warn('[NYC iOS26] WebGPU init failed; retrying complete scene with WebGL2', error);
      try {
        sessionStorage.setItem('nyc-force-webgl2', '1');
      } catch {
        window.location.hash = 'nyc-webgl2';
      }
      window.location.reload();
      return;
    }
    throw error;
  }
  // r187 may silently instantiate a WebGLBackend when a GPU adapter exists
  // but device init fails. Renderer depth settings were made for WebGPU;
  // restart with explicit WebGL2 rather than render with wrong reverse-Z.
  if (isIOS26 && !forceWebGL2 && !renderer.backend.isWebGPUBackend) {
    reportStage('ios26-webgpu-backend-fallback-reload');
    try { sessionStorage.setItem('nyc-force-webgl2', '1'); }
    catch { window.location.hash = 'nyc-webgl2'; }
    window.location.reload();
    return;
  }
  reportStage(renderer.backend.isWebGPUBackend ? 'ios26-webgpu-ready' : 'renderer-ready-webgl2');
  if (renderer.backend.isWebGPUBackend) {
    const gpuDevice = renderer.backend.device;
    gpuDevice?.addEventListener?.('uncapturederror', (event) => {
      reportStage('webgpu-uncaptured-error');
      showBootFailure(event.error || new Error('iOS 26 WebGPU shader/pipeline error'));
    });
    gpuDevice?.lost?.then((reason) => {
      reportStage('webgpu-device-lost');
      showBootFailure(new Error('iOS 26 WebGPU device lost: ' + String(reason?.message || reason?.reason || 'unknown')));
    }).catch((error) => console.warn('[NYC] WebGPU device-loss monitor', error));
  }
  const backendName = renderer.backend.isWebGPUBackend ? 'WebGPU' : 'WebGL 2';
  const limits = renderer.backend?.device?.limits;
  const features = renderer.backend?.device?.features;
  const gl = renderer.backend?.gl;
  diagnostic('renderer-capabilities', { backend: backendName, three: THREE.REVISION, reverseDepth,
    gpuLimits: limits ? Object.fromEntries(['maxTextureDimension2D','maxBufferSize','maxStorageBufferBindingSize','maxColorAttachments','maxColorAttachmentBytesPerSample','maxUniformBufferBindingSize'].map(k => [k, limits[k]])) : null,
    gpuFeatures: features ? Array.from(features) : null,
    webglLimits: gl ? { maxTexture: gl.getParameter(gl.MAX_TEXTURE_SIZE), maxSamples: gl.getParameter(gl.MAX_SAMPLES), maxDrawBuffers: gl.getParameter(gl.MAX_DRAW_BUFFERS), maxColorAttachments: gl.getParameter(gl.MAX_COLOR_ATTACHMENTS) } : null });
  const lastGPUObject = isIOS26 ? instrumentWebGLStartup(renderer, diagnostic) : ()=>null;
  const backendLabel = document.getElementById('touch-backend');
  if (backendLabel) backendLabel.textContent = backendName;
  if (loadingStatus) loadingStatus.textContent = 'Rendering with ' + backendName + ' · building complete NYC world...';
  console.info('[renderer] ' + backendName + ' / Three.js r' + THREE.REVISION);
  markInit('renderer');

  // 2. Build Scene & Physical Atmospheric Sky / PMREM IBL / 4096x4096 Shadow Lighting
  reportStage('lighting-initializing');
  const scene = new THREE.Scene();
  const cooperativeLighting = isIOS26 && (forceWebGL2 || mobileScheduler);
  let v7Restore = null;
  if(v7Scope){
    if(renderer.backend.isWebGPUBackend || !gl || platform?.environmentPack!==true) throw Error('V7 requires verified offline HDR and WebGL2');
    const restored=await globalThis.webkit.messageHandlers.nycCheckpoint.postMessage({kind:'read-v2'});
    assertBootCurrent();
    v7Restore=typeof restored==='string' && restored ? JSON.parse(restored):null;
  }
  const lightingSystem = new LightingSystem(scene, renderer, cooperativeLighting);
  if(v7Restore?.timeOfDay)lightingSystem.applyPreset(v7Restore.timeOfDay,false,true);
  const resourceSnapshot = (phase) => {
    // Renderer accounting is an estimate of tracked allocations, not total GPU-process RSS.
    const info = renderer.info;
    const memory=info?.memory;
    diagnostic('gpu-resource-census', { phase, memory: memory ?? null, render: info?.render ?? null,
      rendererGeometries:Number.isSafeInteger(memory?.geometries)?memory.geometries:null,
      rendererTextures:Number.isSafeInteger(memory?.textures)?memory.textures:null });
  };
  resourceSnapshot('before-environment');
  let environmentCheckpoint = null;
  let runtimeMaintenanceUnits = 0;
  const useBakedEnvironment = cooperativeLighting && !renderer.backend.isWebGPUBackend && platform?.environmentPack === true;
  const readEnvironmentFace = (preset,lod,face) => globalThis.webkit.messageHandlers.nycEnvironment.postMessage({preset,lod,face});
  const drainGPU = async (label) => {
    assertBootCurrent();
    if (bootFailure) throw Error('GPU work cancelled at ' + label);
    const gl = renderer.backend.gl;
    const queue = renderer.backend.device?.queue;
    if (gl) {
      await waitForWebGLFace(gl, async () => {await new Promise(r => setTimeout(r, 16));assertBootCurrent();}, label);
      assertBootCurrent();return;
    }
    if (typeof queue?.onSubmittedWorkDone !== 'function') throw Error('GPU completion API unavailable at ' + label);
    let timer;
    try {
      await Promise.race([queue.onSubmittedWorkDone(), new Promise((_, reject) => {
        timer = setTimeout(() => reject(Error('WebGPU work timed out at ' + label)), 25000);
      })]);
    } finally { clearTimeout(timer); }
  };
  if (cooperativeLighting) {
    reportStage(useBakedEnvironment ? 'lighting-offline-hdr-upload' : 'lighting-pmrem-cooperative');
    const gl = renderer.backend.gl;
    const checkpoint = async (phase, lod, face, point, rect) => {
      assertBootCurrent();
      const label = phase + '-mip' + lod + '-face' + face + '-tile' + rect.x + ',' + rect.y;
      diagnostic('pmrem-' + point, { phase, lod, face, rect, contextLost: gl?.isContextLost() ?? false });
      if (bootFailure || v7Frames?.closed || gl?.isContextLost()) throw Error('GPU context lost/cancelled at ' + label);
      if (point === 'after') {
        await drainGPU(label);
        if (bootFailure || v7Frames?.closed) throw Error('GPU lost/cancelled at ' + label);
        runtimeMaintenanceUnits++;
        diagnostic('pmrem-completed-unit', {phase,lod,face,rect});
      } else await new Promise(r => setTimeout(r, 0));
    };
    checkpoint.tileSize = platform?.submissionTile === 128 ? 128 : 64;
    environmentCheckpoint = checkpoint;
    if (useBakedEnvironment) {
      await lightingSystem.loadBakedEnvironment(readEnvironmentFace, checkpoint);
      diagnostic('offline-hdr-ready', { preset: lightingSystem.activePresetId, size: 256, mipLevels: 6, orientation: 'webgl-render-target' });
    } else await lightingSystem.bakeEnvironmentCooperative(checkpoint);
    diagnostic('gpu-resource-lifecycle', { phase: 'startup-pmrem', scratchReleased: lightingSystem.pmremGenerator === null });
    if (bootFailure) return;
    reportStage('lighting-pmrem-complete');
    resourceSnapshot('after-environment-scratch-release');
  }
  markInit('lighting');

  // On A15, let the already-submitted PMREM commands finish before CPU
  // construction and later scene/shadow/MRT allocations. This is scheduling,
  // not a quality tier; the original environment and effects are retained.
  if (isIOS26 && renderer.backend.isWebGPUBackend) {
    reportStage('lighting-gpu-draining');
    const lightingQueue = renderer.backend.device?.queue;
    if (typeof lightingQueue?.onSubmittedWorkDone !== 'function') {
      throw new Error('WebGPU lighting queue completion unavailable');
    }
    await lightingQueue.onSubmittedWorkDone();
    if (bootFailure) return;
    markInit('lightingGpu');
  }

  // Break long CPU-only startup work at system boundaries on iOS 26.
  // Yielding lets WebKit deliver diagnostics and paint the loading HUD;
  // it neither removes geometry nor changes the final scene.
  const yieldStartup = async () => {await new Promise(resolve => setTimeout(resolve, 0));assertBootCurrent();};
  reportStage('city-building');
  if (loadingStatus) {
    loadingStatus.textContent = 'Constructing Manhattan Grid, Landmarks & Streetscape...';
  }

  // 3. Build Manhattan Geography, Iconic Landmarks, Blocks, Street Details & Traffic
  const cityGrid = buildCityGrid(scene);
  markInit('cityGrid');
  if (isIOS26) { await yieldStartup(); if (bootFailure) return; }
  reportStage('city-boroughs-building');
  const boroughs = buildBoroughs(scene, { sidewalks: cityGrid.sidewalks });
  markInit('boroughs');
  if (isIOS26) { await yieldStartup(); if (bootFailure) return; }
  const { colliders: landmarkColliders } = buildLandmarks(scene);
  markInit('landmarks');
  assertBootCurrent();
  reportStage('city-blocks-building');
  const cityBlocks = buildCityBlocks(scene);
  markInit('blocks');
  if (isIOS26) { await yieldStartup(); if (bootFailure) return; }
  const allColliders = [...landmarkColliders, ...cityBlocks.colliders, ...boroughs.colliders, ...(cityGrid.colliders || [])];

  reportStage('city-street-details-building');
  const streetDetails = buildStreetDetails(scene);
  markInit('streetDetails');
  if (isIOS26) { await yieldStartup(); if (bootFailure) return; }
  // Buildings turned along non-grid streets have oriented colliders whose world bounds reach past their lots: they stay
  // inside the property line anyway, so the road network (lanes & sidewalks) doesn't need them.
  // Elevated building sections that clear even a bus don't obstruct ground traffic.
  reportStage('city-traffic-building');
  const trafficSystem = createTrafficSystem(scene, cityGrid.sidewalks, [
    ...cityGrid.footprints,
    ...streetDetails.footprints,
    ...allColliders.filter((c) => !c.obb && (c.minY ?? 0) < 3.5)
  ]);
  markInit('traffic');
  const highwayTraffic = createHighwayTraffic(scene, cityGrid.highwayLanes);
  buildRoadPaint(scene, trafficSystem.network);
  markInit('roadPaint');
  if (isIOS26) { await yieldStartup(); if (bootFailure) return; }

  // 4. Initialize Third-Person Controllers (Person, Car, Cyclist, Helicopter) & Multi-Camera System
  reportStage('city-controllers-building');
  const controllerManager = new ThirdPersonControllerManager(scene, allColliders);
  // Reuse teleport placement so saved players return at rest, close to their last positions.
  try {
    let saved = v7Scope && v7Restore ? {...v7Restore,version:1}:null;
    if(!v7Scope){
    try { saved = JSON.parse(localStorage.getItem('nyc-player-state')); } catch {}
    try {
      const restored = await globalThis.webkit?.messageHandlers?.nycCheckpoint?.postMessage({kind:'read'});
      const nativeSaved = typeof restored === 'string' ? JSON.parse(restored) : null;
      if (nativeSaved?.version === 1 && nativeSaved.savedAt > (saved?.savedAt || 0)) saved = nativeSaved;
      diagnostic('player-checkpoint-restore',{native:!!nativeSaved,version:saved?.version??null});
    } catch (error) { diagnostic('player-checkpoint-restore-warning',String(error?.message||error)); }
    }
    if (saved?.version === 1) {
      for (const mode of Object.keys(controllerManager.entities)) {
        const p = saved.entities?.[mode];
        if (!p || ![p.x, p.y, p.z, p.heading].every(Number.isFinite)) continue;
        controllerManager.setMode(mode);
        controllerManager.teleportActiveTo(p.x, p.z, p.heading, p.y);
      }
      controllerManager.setMode(Object.prototype.hasOwnProperty.call(controllerManager.entities, saved.activeMode) ? saved.activeMode : 'car');
    }
  } catch { /* Missing or unavailable storage does not prevent playing. */ }

  function playerCheckpoint() {
      const entities = Object.fromEntries(Object.entries(controllerManager.entities).map(([mode, entity]) => [mode, {
        x: entity.position.x, y: entity.position.y, z: entity.position.z, heading: entity.heading
      }]));
      return { version: 1, savedAt: Date.now(), activeMode: controllerManager.activeMode, entities };
  }
  function savePlayerState() {
    if(v7Scope)return; // V2 native actor is the sole writer.
    try { localStorage.setItem('nyc-player-state', JSON.stringify(playerCheckpoint())); }
    catch { /* Native checkpoint watchdog is the independent fallback. */ }
  }

  const cameraSystem = new CameraSystem(renderer.domElement, controllerManager);
  const touchControls = new TouchControls(controllerManager, {
    onHorn: () => {
      if (controllerManager.activeMode === 'car') audioSystem.honk(controllerManager.getActiveEntity());
    },
    onCameraReset: () => {
      cameraSystem.resetOrbit();
      selectCamera('chase', true);
    },
    onCycleCamera: () => cycleCamera(1),
    onOpenMap: () => mapSystem.toggleFullMap(true)
  });
  const soundButton = document.getElementById('btn-sound');
  const audioSystem = new CityAudioSystem({ controllerManager, trafficSystem, highwayTraffic, streetDetails }, {
    onStateChange: updateSoundButton
  });
  function updateSoundButton() {
    if (!soundButton) return;
    soundButton.disabled = !audioSystem.supported;
    soundButton.setAttribute('aria-pressed', String(audioSystem.enabled));
    soundButton.setAttribute('aria-label', audioSystem.enabled ? 'Mute sound' : 'Enable sound');
    soundButton.title = audioSystem.supported ? `${audioSystem.enabled ? 'Mute' : 'Enable'} sound [N]` : 'Web Audio is unavailable';
    soundButton.querySelector('use').setAttribute('href', audioSystem.enabled ? '#i-sound' : '#i-sound-off');
  }
  soundButton?.addEventListener('click', () => audioSystem.setEnabled(!audioSystem.enabled));
  updateSoundButton();
  // pagehide also covers navigation away on mobile; preserve the context across back-forward cache restores.
  window.addEventListener('pagehide', (event) => {
    savePlayerState();
    if (!event.persisted) audioSystem.dispose();
  });
  document.addEventListener('visibilitychange', () => { if (document.hidden) savePlayerState(); });
  markInit('controllers');

  // Island-wide static geometry: chunk & distance-cull the small props, shadow stand-ins for the big casters
  // (scene-culling.js)
  const cullingRoots = ['ManhattanCityGrid', 'ManhattanCityBlocks', 'ManhattanStreetDetails', 'ManhattanLandmarks', 'Boroughs']
    .map((name) => scene.getObjectByName(name))
    .filter(Boolean);
  reportStage('city-culling-building');
  setupSceneCulling(scene, cullingRoots, lightingSystem.sunLight.shadow);
  markInit('culling');

  // On WebGPU, small InstancedMeshes (<= 1000 instances) keep their matrices in uniform buffers that three.js
  // re-uploads on every draw of every pass (~2.5 MB/frame with the shadow cascades, stalling the GPU queue).
  // Storage attributes only upload when needed; WebGL2 needs ordinary instanced attributes for correct transforms.
  if (renderer.backend.isWebGPUBackend) {
    reportStage('webgpu-instance-attributes');
    scene.traverse((object) => {
      if (object.isInstancedMesh) {
        object.instanceMatrix = new THREE.StorageInstancedBufferAttribute(object.instanceMatrix.array, 16);
      }
    });
  }

  reportStage('pipeline-building');
  // 5. TSL RenderPipeline with Half-Res Screen Space Reflections (SSRNode), Bloom & Filmic Toning
  //    Fade out distant and matte surfaces so SSR spends its rays on visible glossy reflections.
  const scenePass = pass(scene, cameraSystem.camera);
  // The multisampled colour attachments (output, normal, metalRough) only need resolving, never storing: discarding
  // them spares the GPU writing 3 x 4 samples per pixel to memory every frame (transient, memoryless attachments where
  // the browser supports them). The multisampled depth stays stored: SSR reads it.
  scenePass.renderTarget.storeMultisampledColorBuffer = false;
  const ssrFade = smoothstep(360.0, 180.0, positionView.z.negate());
  const maxSSRRoughness = 0.75;
  const sceneMRT = mrt({
    output: output,
    normal: normalView,
    metalRough: vec2(roughness.lessThan(maxSSRRoughness).select(metalness.mul(ssrFade), 0), roughness)
  });
  sceneMRT.setBlendMode('normal', new THREE.BlendMode(THREE.MaterialBlending));
  sceneMRT.setBlendMode('metalRough', new THREE.BlendMode(THREE.MaterialBlending));
  scenePass.setMRT(sceneMRT);

  const scenePassColor = scenePass.getTextureNode('output');
  const scenePassDepth = scenePass.getTextureNode('depth');
  const scenePassNormal = scenePass.getTextureNode('normal');
  const scenePassMetalRough = scenePass.getTextureNode('metalRough');

  const ssrPass = ssr(scenePassColor, scenePassDepth, scenePassNormal, {
    metalnessNode: scenePassMetalRough.r,
    roughnessNode: scenePassMetalRough.g,
    camera: cameraSystem.camera
  });
  ssrPass.resolutionScale = 0.5;
  ssrPass.blurQuality = 1;
  ssrPass.maxDistance.value = 42;
  ssrPass.thickness.value = 0.85;
  // Fewer coarse steps, then refine detected hits to keep reflection edges precise.
  ssrPass.quality.value = 0.25;
  ssrPass.binaryRefine = true;
  ssrPass.intensity.value = 0.50;
  ssrPass.screenEdgeFadeBlack = true;

  // Roughness mip blur must not spread reflections back onto matte or nonreflective surfaces.
  const reflectionMask = scenePassMetalRough.r.greaterThan(0).select(smoothstep(maxSSRRoughness, 0.55, scenePassMetalRough.g), 0);
  const reflections = ssrPass.mul(reflectionMask);
  const colorGrade = createPostProcessing(renderer, scenePassColor, reflections);
  const renderPipeline = new THREE.RenderPipeline(renderer, colorGrade.outputNode);
  // WebGL2 compatibility mode still draws the full scene, TSL node
  // materials, shadows and five boroughs; it only bypasses MRT / SSR / bloom.
  const drawScene = () => useDirectRender
    ? renderer.render(scene, cameraSystem.camera) : renderPipeline.render();
  const hasVisiblePixels = () => {
    // Safari/WKWebView can expose the WebGL2 context on the canvas
    // even when the Three.js backend wrapper does not expose .gl.
    const gl = renderer.backend?.gl ||
      (forceWebGL2 ? renderer.domElement.getContext('webgl2') : null);
    if (!gl || gl.isContextLost()) return null;
    const w = gl.drawingBufferWidth, h = gl.drawingBufferHeight;
    if (!w || !h) return null;
    // Read the actual onscreen drawing buffer, not the MRT currently cached
    // in WebGLBackend's framebuffer binding. Restore READ binding afterwards.
    const previousRead = gl.getParameter(gl.READ_FRAMEBUFFER_BINDING);
    try {
      gl.bindFramebuffer(gl.READ_FRAMEBUFFER, null);
      gl.readBuffer(gl.BACK);
      // An unsupported readBuffer/readPixels combination on iOS must NOT
      // be interpreted as a successfully rendered scene.
      if (gl.getError() !== gl.NO_ERROR) return null;
      const rgba = new Uint8Array(4);
      for (const [x, y] of [[0.2, 0.2], [0.5, 0.5], [0.8, 0.8], [0.5, 0.9]]) {
        gl.readPixels(Math.floor(x * (w - 1)), Math.floor(y * (h - 1)), 1, 1, gl.RGBA, gl.UNSIGNED_BYTE, rgba);
        if (gl.getError() !== gl.NO_ERROR) return null;
        if (rgba[0] + rgba[1] + rgba[2] > 18) return true;
      }
      return false;
    } catch (error) {
      console.warn('[NYC] Cannot sample drawing buffer', error);
      return null;
    } finally {
      gl.bindFramebuffer(gl.READ_FRAMEBUFFER, previousRead);
    }
  };

  // 6. Wire UI Controls (Strictly using safe DOM APIs: textContent, classList, addEventListener)
  const modeButtons = document.querySelectorAll('[data-mode]');
  const cameraButtons = document.querySelectorAll('[data-camera]');
  const timeButtons = document.querySelectorAll('[data-time]');
  const teleportButtons = document.querySelectorAll('[data-teleport]');
  const hudToggleBtn = document.getElementById('btn-toggle-hud');
  const modeSwitch = document.getElementById('mode-switch');
  touchControls.onAvailabilityChange = placeModeIndicator;

  const elFps = document.getElementById('hud-fps');
  const elMode = document.getElementById('hud-active-mode');
  const elCamera = document.getElementById('hud-active-camera');
  const elSpeed = document.getElementById('hud-speed');
  const elSpeedMeter = document.getElementById('hud-speed-meter');
  const elAltitude = document.getElementById('hud-altitude');
  const elLocation = document.getElementById('hud-location');
  const elControlsHint = document.getElementById('hud-controls-hint');
  const gamepadControls = new GamepadControls(controllerManager, cameraSystem, {
    onCycleMode: (step) => {
      const modes = ['person', 'car', 'cyclist', 'helicopter'];
      selectMode(modes[(modes.indexOf(controllerManager.activeMode) + step + modes.length) % modes.length]);
    },
    onCycleCamera: cycleCamera,
    onToggleMap: () => mapSystem.toggleFullMap(!mapSystem.isFullMapOpen),
    onCloseMap: () => mapSystem.toggleFullMap(false)
  });

  // Keyboard guide for each mode: [keys, action]
  const controlHints = {
    person: [[['W', 'S'], 'Walk'], [['A', 'D'], 'Turn'], [['Shift'], 'Sprint'], [['Space'], 'Jump'], [['Drag'], 'Orbit']],
    car: [[['W', 'S'], 'Drive / Reverse'], [['A', 'D'], 'Steer'], [['Shift'], 'Boost'], [['B'], 'Horn'], [['Drag'], 'Orbit']],
    cyclist: [[['W', 'S'], 'Pedal / Brake'], [['A', 'D'], 'Lean & Turn'], [['Shift'], 'Sprint'], [['Drag'], 'Orbit']],
    helicopter: [[['W', 'S'], 'Pitch'], [['A', 'D'], 'Yaw'], [['Space', 'E'], 'Ascend'], [['Q', 'C'], 'Descend'], [['Shift'], 'Boost']]
  };
  // Boosted top speeds in mph (controllers.js caps them at 8.2, 36, 19 & 52 m/s): full scale of the speed meter
  const topSpeedMph = { person: 18, car: 81, cyclist: 43, helicopter: 116 };

  function renderControlHints(mode) {
    if (!elControlsHint) return;
    const items = (controlHints[mode] || []).map(([keys, action]) => {
      const item = document.createElement('span');
      item.className = 'hint';
      for (const key of keys) {
        const kbd = document.createElement('kbd');
        kbd.textContent = key;
        item.appendChild(kbd);
      }
      const label = document.createElement('span');
      label.className = 'hint-label';
      label.textContent = action;
      item.appendChild(label);
      return item;
    });
    elControlsHint.replaceChildren(...items);
  }

  // The taxi-yellow pill under the selected mode glides from button to button
  function placeModeIndicator() {
    const active = modeSwitch ? modeSwitch.querySelector('.mode-btn.active') : null;
    if (!active) return;
    modeSwitch.style.setProperty('--ind-x', `${active.offsetLeft}px`);
    modeSwitch.style.setProperty('--ind-w', `${active.offsetWidth}px`);
  }

  let nativeGameHost = null;

  function selectMode(mode) {
    if(deferV7Mutation('mode',()=>selectMode(mode)))return;
    if(v7Frames)v7ShadowPrimed=false;
    controllerManager.setMode(mode);
    touchControls.setMode(controllerManager.activeMode);
    gamepadControls.reset();
    modeButtons.forEach((btn) => {
      btn.classList.toggle('active', btn.getAttribute('data-mode') === mode);
    });
    document.body.dataset.mode = mode;
    placeModeIndicator();
    const ent = controllerManager.getActiveEntity();
    if (elMode) elMode.textContent = ent.label;
    renderControlHints(mode);
    nativeGameHost?.modeChanged(controllerManager.activeMode);

    // If currently on a static scenic camera, switch to 3rd-Person Chase so user sees their selected character/vehicle
    const currentCam = cameraSystem.getActivePreset();
    if (currentCam.category !== 'follow') {
      selectCamera('chase', false);
    }
  }

  function selectCamera(camId, snap = false) {
    if(deferV7Mutation('camera',()=>selectCamera(camId,snap)))return;
    if(v7Frames)v7ShadowPrimed=false;
    cameraSystem.setCameraPreset(camId, snap);
    cameraButtons.forEach((btn) => {
      btn.classList.toggle('active', btn.getAttribute('data-camera') === camId);
    });
    const preset = cameraSystem.getActivePreset();
    if (elCamera) elCamera.textContent = preset.name;
  }

  // Steps through CAMERA_PRESETS (V / Shift+V, and the arrows either side of the camera name)
  function cycleCamera(step) {
    if(deferV7Mutation('cycle',()=>cycleCamera(step)))return;
    const n = CAMERA_PRESETS.length;
    const idx = CAMERA_PRESETS.findIndex((p) => p.id === cameraSystem.activePresetId);
    selectCamera(CAMERA_PRESETS[(idx + step + n) % n].id, true);
  }

  function commitTimeUI(timeId) {
    colorGrade.applyPreset(lightingSystem.activePresetId);
    timeButtons.forEach((btn) => {
      btn.classList.toggle('active', btn.getAttribute('data-time') === timeId);
    });
  }
  const lightingGate = cooperativeLighting ? new GPUWorkGate(async timeId => {
    if (lightingSystem.activePresetId === timeId && lightingSystem.envRenderTarget) return;
    diagnostic('runtime-lighting-begin', { timeId });
    if(v7Scope){window.__NYC_V7_INPUT__?.(false);v7Frames?.cancelProbe();reportStage('v7-maintenance-begin',{units:runtimeMaintenanceUnits});}
    // Drain the preceding frame before repurposing the renderer's targets.
    await drainGPU('runtime-lighting-before');
    if (frameGovernor?.pending) await new Promise(resolve => {
      const poll = () => frameGovernor.pending ? setTimeout(poll, 8) : resolve();
      poll();
    });
    if (bootFailure || v7Frames?.closed) throw Error('runtime lighting cancelled');
    const work=v7Resources?.beginGPU();
    if(v7Resources&&!work)throw Error('maintenance resource work overlap');
    try{
      lightingSystem.applyPreset(timeId, false, true);
      if (useBakedEnvironment) await lightingSystem.loadBakedEnvironment(readEnvironmentFace, environmentCheckpoint);
      else await lightingSystem.bakeEnvironmentCooperative(environmentCheckpoint);
      if(v7Resources){
        if(!v7Resources.endGPU(work,true))throw Error('maintenance resource completion mismatch');
        v7Resources.observe('active-hdr',{kind:'in-use',bytes:4193280,handle:lightingSystem.envRenderTarget});
      }
    }catch(error){if(work)v7Resources.endGPU(work,false);throw error;}
    if (bootFailure || v7Frames?.closed) throw Error('runtime lighting interrupted');
    commitTimeUI(timeId);
    diagnostic('runtime-lighting-complete', { timeId, scratchReleased: lightingSystem.pmremGenerator === null });
    if(v7Scope)reportStage('v7-maintenance-complete',{units:runtimeMaintenanceUnits});
  }, showBootFailure) : null;
  function selectTime(timeId) {
    if(deferV7Mutation('time',()=>selectTime(timeId)))return;
    if(v7Frames&&!v7Input)return; // no second maintenance intent while native gate is locked
    if (lightingGate) {
      if (!lightingGate.busy && lightingSystem.activePresetId === timeId && lightingSystem.envRenderTarget) {
        commitTimeUI(timeId);
        return;
      }
      lightingGate.request(timeId);
      return;
    }
    lightingSystem.applyPreset(timeId);
    commitTimeUI(timeId);
  }
  if (lightingGate) {
    lightingGate.setPaused(document.hidden);
    document.addEventListener('visibilitychange', () => lightingGate.setPaused(document.hidden || runtimeState.active === false));
    window.addEventListener('pagehide', e => { if (!e.persisted) lightingGate.close(); });
  }
  window.addEventListener('nyc-native-runtime-state', () => lightingGate?.setPaused(document.hidden || runtimeState.active === false));
  window.addEventListener('nyc-native-memory-warning', () => {
    if(v7Resources){v7Resources.pressure=true;}
    resourceSnapshot('memory-warning');
    diagnostic('gpu-resource-pressure', { stage: bootStage, lightingBusy: lightingGate?.busy ?? false,
      memory: renderer.info?.memory ?? null });
  });

  // Popovers (native [popover]: light dismiss & Esc for free) open against the control that toggles them: data-anchor
  // names the element they sit above / below, data-align the one whose right edge they line up with
  const popovers = document.querySelectorAll('.popover[popover]');
  const supportsPopover = typeof HTMLElement.prototype.togglePopover === 'function';
  if (!supportsPopover) document.body.classList.add('legacy-popovers');
  function closePopovers() {
    popovers.forEach((pop) => {
      if (supportsPopover) {
        if (pop.matches(':popover-open')) pop.hidePopover();
      } else {
        pop.classList.remove('is-legacy-open');
        const invoker = document.querySelector('[popovertarget="' + pop.id + '"]');
        if (invoker) invoker.classList.remove('is-open');
      }
    });
  }
  // iOS 15 WKWebView has no native HTML popover API. Preserve the menu buttons.
  if (!supportsPopover) {
    document.querySelectorAll('[popovertarget]').forEach((button) => {
      const target = document.getElementById(button.getAttribute('popovertarget'));
      if (!target || !target.classList.contains('popover')) return;
      button.addEventListener('click', () => {
        const wasOpen = target.classList.contains('is-legacy-open');
        closePopovers();
        if (wasOpen) return;
        const rect = button.getBoundingClientRect();
        target.style.right = Math.max(8, innerWidth - rect.right) + 'px';
        target.style.top = 'auto';
        target.style.bottom = (innerHeight - rect.top + 8) + 'px';
        target.style.maxHeight = Math.max(120, rect.top - 16) + 'px';
        target.classList.add('is-legacy-open');
        button.classList.add('is-open');
      });
    });
    document.addEventListener('pointerdown', (event) => {
      if (!event.target.closest('.popover,[popovertarget]')) closePopovers();
    });
    window.addEventListener('keydown', (event) => { if (event.key === 'Escape') closePopovers(); });
  }
  popovers.forEach((pop) => {
    const invoker = document.querySelector(`[popovertarget="${pop.id}"]`);
    pop.addEventListener('beforetoggle', (e) => {
      const open = e.newState === 'open';
      if (invoker) invoker.classList.toggle('is-open', open);
      if (!open) return;
      const anchor = document.getElementById(pop.dataset.anchor) || invoker;
      const align = document.getElementById(pop.dataset.align) || invoker;
      if (!anchor || !align) return;
      const r = anchor.getBoundingClientRect();
      const spaceAbove = Math.max(0, r.top - 20);
      const spaceBelow = Math.max(0, window.innerHeight - r.bottom - 20);
      let above = pop.dataset.side === 'above';
      // The camera control moves to the top on touch screens; open toward the available space.
      if ((above ? spaceAbove : spaceBelow) < 160) above = spaceAbove > spaceBelow;
      pop.style.right = `${Math.max(8, window.innerWidth - align.getBoundingClientRect().right)}px`;
      if (above) {
        pop.style.top = 'auto';
        pop.style.bottom = `${window.innerHeight - r.top + 8}px`;
        pop.style.maxHeight = `${spaceAbove}px`;
      } else {
        pop.style.bottom = 'auto';
        pop.style.top = `${r.bottom + 8}px`;
        pop.style.maxHeight = `${spaceBelow}px`;
      }
    });
  });

  modeButtons.forEach((btn) => {
    btn.addEventListener('click', () => {
      selectMode(btn.getAttribute('data-mode'));
    });
  });

  cameraButtons.forEach((btn) => {
    btn.addEventListener('click', () => {
      selectCamera(btn.getAttribute('data-camera'), true);
      closePopovers();
    });
  });

  const camPrevBtn = document.getElementById('cam-prev');
  const camNextBtn = document.getElementById('cam-next');
  if (camPrevBtn) camPrevBtn.addEventListener('click', () => cycleCamera(-1));
  if (camNextBtn) camNextBtn.addEventListener('click', () => cycleCamera(1));

  timeButtons.forEach((btn) => {
    btn.addEventListener('click', () => {
      selectTime(btn.getAttribute('data-time'));
    });
  });

  // A mouse click mustn't leave the focus on a HUD button, or Space (jump / ascend) and Enter would press it again
  document.addEventListener('click', (e) => {
    const btn = e.target instanceof Element ? e.target.closest('button') : null;
    if (btn && e.detail > 0) btn.blur();
  });

  // Where you are: the place's name over its street corner, drawn as a pair of NYC street-name signs
  const roadNames = new Set(ROADS.map((r) => r.name));
  const placeNames = new Set(NYC_LANDMARKS.map((l) => l.name));
  let locationText = '';
  function renderLocation(label) {
    if (!elLocation || label === locationText) return;
    locationText = label;
    let place = '';
    let streets = label;
    const split = label.indexOf(' · ');
    if (split >= 0) {
      place = label.slice(0, split);
      streets = label.slice(split + 3);
    } else if (placeNames.has(label) || (!label.includes(' & ') && !roadNames.has(label))) {
      place = label;
      streets = '';
    }
    const nodes = [];
    if (place) {
      const el = document.createElement('div');
      el.className = 'location-place';
      el.textContent = place;
      nodes.push(el);
    }
    if (streets) {
      const row = document.createElement('div');
      row.className = 'location-signs';
      if (streets.startsWith('near ')) {
        streets = streets.slice(5);
        const near = document.createElement('span');
        near.className = 'location-near';
        near.textContent = 'near';
        row.appendChild(near);
      }
      for (const name of streets.split(' & ')) {
        const sign = document.createElement('span');
        sign.className = 'street-sign';
        sign.textContent = name;
        row.appendChild(sign);
      }
      nodes.push(row);
    }
    elLocation.replaceChildren(...nodes);
  }

  function teleportTo(x, z, heading = Math.PI) {
    if(deferV7Mutation('teleport',()=>teleportTo(x,z,heading)))return;
    if(v7Frames)v7ShadowPrimed=false;
    const destination = controllerManager.teleportActiveTo(x, z, heading);
    touchControls.reset();
    gamepadControls.reset();
    cameraSystem.resetForTeleport();
    selectCamera('chase', true);
    mapSystem.waypoint = {
      x: destination.x,
      z: destination.z,
      name: getLocationLabel(destination.x, destination.z)
    };
    return destination;
  }

  const mapSystem = new NYCMapSystem({
    controllerManager,
    cameraSystem,
    trafficSystem,
    allBlocks: cityBlocks.allBlocks,
    onToggle: (open) => {
      controllerManager.resetInput();
      touchControls.setEnabled(!open);
      gamepadControls.setEnabled(!open);
      nativeGameHost?.mapChanged(open);
      const mapHint = document.getElementById('fullmap-hover-info');
      if (open && touchControls.available && mapHint) {
        mapHint.textContent = 'Tap to teleport · Drag to pan · Use + / − to zoom';
      }
    },
    onTeleport: teleportTo
  });

  // Native SwiftUI controls are the interaction layer of the IPA.
  // The local Three.js canvas remains the renderer and camera gesture surface.
  nativeGameHost = installNativeGameHost({
    controller: controllerManager,
    onMode: selectMode,
    onCameraCycle: () => cycleCamera(1),
    onCameraReset: () => { cameraSystem.resetOrbit(); selectCamera('chase', true); },
    onMap: (open) => mapSystem.toggleFullMap(open),
    isMapOpen: () => mapSystem.isFullMapOpen,
    onHorn: () => {
      if (controllerManager.activeMode === 'car') audioSystem.honk(controllerManager.getActiveEntity());
    },
    onTime: selectTime
  });

  teleportButtons.forEach((btn) => {
    btn.addEventListener('click', () => {
      const key = btn.getAttribute('data-teleport');
      const loc = TELEPORT_LOCATIONS[key];
      if (loc) {
        teleportTo(loc.x, loc.z, loc.heading);
      }
      closePopovers();
    });
  });

  const openMapBtn = document.getElementById('btn-open-map');
  if (openMapBtn) openMapBtn.addEventListener('click', () => mapSystem.toggleFullMap(true));

  if (hudToggleBtn) {
    hudToggleBtn.addEventListener('click', () => {
      document.body.classList.toggle('hud-minimized');
      const isMin = document.body.classList.contains('hud-minimized');
      hudToggleBtn.setAttribute('aria-pressed', String(isMin));
      hudToggleBtn.setAttribute('aria-label', isMin ? 'Show HUD' : 'Hide HUD');
      hudToggleBtn.title = isMin ? 'Show the HUD [H]' : 'Clean view: hide the HUD [H]';
      if (isMin) closePopovers();
    });
  }

  // Global keyboard shortcuts for modes (1-4), cameras (V / 5-0), and HUD (H)
  window.addEventListener('keydown', (e) => {
    if (isTypingInField(e)) return;
    switch (e.code) {
      case 'Digit1':
        selectMode('person');
        break;
      case 'Digit2':
        selectMode('car');
        break;
      case 'Digit3':
        selectMode('cyclist');
        break;
      case 'Digit4':
        selectMode('helicopter');
        break;
      case 'Digit5':
        selectCamera('chase', true);
        break;
      case 'Digit6':
        selectCamera('action', true);
        break;
      case 'Digit7':
        selectCamera('pov', true);
        break;
      case 'Digit8':
        selectCamera('fifthAve', true);
        break;
      case 'Digit9':
        selectCamera('timesSquare', true);
        break;
      case 'Digit0':
        selectCamera('chryslerGCT', true);
        break;
      case 'KeyV':
        cycleCamera(e.shiftKey ? -1 : 1);
        break;
      case 'KeyH':
        if (hudToggleBtn) hudToggleBtn.click();
        break;
      case 'KeyN':
        if (!e.repeat && !e.metaKey && !e.ctrlKey && !e.altKey) audioSystem.setEnabled(!audioSystem.enabled);
        break;
      case 'KeyB':
        if (!e.repeat && !e.metaKey && !e.ctrlKey && !e.altKey && !mapSystem.isFullMapOpen) audioSystem.honk(controllerManager.getActiveEntity());
        break;
    }
  });

  // WKWebView may navigate while its SwiftUI parent still has a zero-sized
  // frame. A resize event can precede this handler's installation. Track the
  // real canvas container size as well, without changing render resolution.
  let viewportWidth = 0;
  let viewportHeight = 0;
  let viewportAvailable = false;
  let viewportRevision = 0;
  let startupCompilation = false;
  function synchronizeViewport() {
    const bounds = container.getBoundingClientRect();
    const width = Math.round(isIOS26 ? bounds.width : bounds.width || window.innerWidth);
    const height = Math.round(isIOS26 ? bounds.height : bounds.height || window.innerHeight);
    viewportAvailable = Number.isFinite(width) && Number.isFinite(height) && width >= 2 && height >= 2;
    if (!viewportAvailable) return false;
    // An exclusive PMREM bake temporarily owns the renderer and its targets.
    if (lightingGate?.busy) return false;
    if (frameGovernor?.pending || startupCompilation || v7Frames?.queue.current) return false;
    if (viewportWidth === width && viewportHeight === height) return true;
    viewportWidth = width;
    viewportHeight = height;
    viewportRevision++;
    diagnostic('viewport', { width, height, revision: viewportRevision, dpr: window.devicePixelRatio });
    cameraSystem.onResize(width, height);
    renderer.setSize(width, height);
    placeModeIndicator();
    if (mapSystem.isFullMapOpen) {
      mapSystem.resizeFullCanvas();
      mapSystem.renderFullMap();
    }
    return true;
  }
  window.addEventListener('resize', synchronizeViewport);
  const viewportObserver = typeof ResizeObserver === 'function'
    ? new ResizeObserver(synchronizeViewport) : null;
  viewportObserver?.observe(container);
  window.addEventListener('pagehide', () => viewportObserver?.disconnect(), { once: true });
  synchronizeViewport();

  // Initialize the UI and chase camera around the restored player, or the default taxi on a first visit.
  selectMode(controllerManager.activeMode);
  selectCamera(v7Restore?.cameraPreset || 'chase', true);
  selectTime(v7Restore?.timeOfDay || 'golden');
  // Native pedals remain inactive until the GPU has completed the first frame.
  // the web fonts change the buttons' widths once they arrive
  if (document.fonts) document.fonts.ready.then(placeModeIndicator);
  markInit('ui');

  // The loading screen stays up while the shaders compile (precompileShaders() & the warm-up frame, see the loop) and
  // until the first frame is on screen
  if (loadingStatus) {
    loadingStatus.textContent = 'Compiling Shaders & Render Pipelines...';
  }

  // 6b. Shader pre-compilation behind the loading screen. Three.js r187 has
  //     a confirmed concurrent compileAsync() state-race (#35315, fixed for
  //     r188): concurrent calls share mutable _precompilationState, target and
  //     MRT state. Serialize the async calls until our pinned Three.js version
  //     is upgraded and verified. This changes startup scheduling ONLY; it
  //     does not remove any shader, scene effect, geometry or texture.
  const COMPILE_POOL = 1;
  let shaderCompileErrors = 0;
  let firstShaderCompileError = '';
  const nextTask = () => (globalThis.scheduler?.yield ? globalThis.scheduler.yield() : new Promise((resolve) => setTimeout(resolve, 0)));
  let v7SunShadowNode = null;
  const v7GeometryInventory=v7Scope?inventoryGeometry(scene):null;
  function v7TargetCensus(){
    if(!v7Scope)return {};
    const shadow=estimateRenderTarget(v7SunShadowNode?.shadowMap,THREE),mrt=estimateRenderTarget(scenePass.renderTarget,THREE);
    return {...v7GeometryInventory,shadowEstimateBytes:shadow.attachmentBytes,shadowMSAAEstimateBytes:shadow.multisampleEstimateBytes,
      mrtEstimateBytes:mrt.attachmentBytes,mrtMSAAEstimateBytes:mrt.multisampleEstimateBytes,
      unknownAttachments:shadow.unknownAttachments+mrt.unknownAttachments};
  }
  async function precompileShaders(mobileVisibleOnly = false, sceneOnly = false) {
    if (sceneOnly) {
      // Real scene attachment configuration; never execute the empty SSR/Bloom graph.
      const size = renderer.getDrawingBufferSize(new THREE.Vector2());
      if (size.x <= 64 || size.y <= 64) throw Error('V7 scene precompile requires full viewport');
      scenePass.setup({renderer});
      scenePass.setSize(size.x,size.y);
    } else {
      const priorVisibility = scene.visible;
      scene.visible = false;
      try { renderPipeline.render(); }
      finally { scene.visible = priorVisibility; }
      if (mobileVisibleOnly) await drainGPU('empty-postfx');
      markInit('postFX');
    }

    // Every visible object with frustum culling off (like the warm-up frame, see the loop). Plain meshes that share
    // a material share its shader, so one job compiles them in turn (the first build serves the rest); every
    // instanced mesh gets a build of its own unless its chunks share a pipeline
    const culled = [];
    const jobs = [];
    const jobByMaterial = new Map();
    const pipelines = new Set();
    const camera = cameraSystem.camera;
    let frustum = null;
    if (mobileVisibleOnly) {
      camera.updateMatrixWorld(true);
      scene.updateMatrixWorld(true);
      updateSceneCulling(camera.position);
      frustum = new THREE.Frustum().setFromProjectionMatrix(
        new THREE.Matrix4().multiplyMatrices(camera.projectionMatrix,camera.matrixWorldInverse),
        renderer.coordinateSystem, renderer.reversedDepthBuffer);
    }
    scene.traverseVisible((o) => {
      if (!mobileVisibleOnly && o.frustumCulled) {
        culled.push(o);
        o.frustumCulled = false;
      }
      if (!o.isMesh && !o.isLine && !o.isPoints && !o.isSprite) return;
      // Use the first visible chunk: the original representative may be in an inactive tree cell. Shadow stand-ins
      // only draw in the shadow maps (the warm-up frame compiles those).
      if (o.userData.shadowProxy) return;
      if (mobileVisibleOnly && (!o.layers.test(camera.layers) || (o.frustumCulled && !o.isSprite && !frustum.intersectsObject(o)))) return;
      const pipeline = mobileVisibleOnly ? firstFramePipelineKey(o) : (o.userData.sharesPipelineWith || o);
      if (pipelines.has(pipeline)) return;
      pipelines.add(pipeline);
      if (mobileVisibleOnly || o.isInstancedMesh || Array.isArray(o.material)) {
        jobs.push([o]);
        return;
      }
      let job = jobByMaterial.get(o.material);
      if (!job) {
        job = [];
        jobByMaterial.set(o.material, job);
        jobs.push(job);
      }
      job.push(o);
    });

    diagnostic('startup-compile-plan',{mobileVisibleOnly,jobs:jobs.length});
    // Do not render the entire two-cascade atlas on each individual compile.
    // Keep shadow features enabled in shader keys; only suspend atlas refresh.
    const shadow = lightingSystem.sunLight.shadow;
    const previousShadow = [shadow.autoUpdate,shadow.needsUpdate];
    if(mobileVisibleOnly){shadow.autoUpdate=false;shadow.needsUpdate=false;}
    const savedPipeline = {target:renderer.getRenderTarget(),mrt:renderer.getMRT(),tone:renderer.toneMapping,space:renderer.outputColorSpace,xr:renderer.xr.enabled};
    if (sceneOnly) {
      renderer.toneMapping=THREE.NoToneMapping;
      renderer.outputColorSpace=THREE.ColorManagement.workingColorSpace;
      renderer.xr.enabled=false;
    }
    renderer.setRenderTarget(scenePass.renderTarget);
    renderer.setMRT(sceneMRT);
    const compile = async (object) => {
      // Prevent overlapping compileAsync calls on the same renderer in r187.
      // Yield only BETWEEN render objects, not inside another live compile.
      await nextTask();
      try {
        if (sceneOnly) assertBootCurrent();
        if (bootFailure || gl?.isContextLost()) throw Error('GPU lost before startup compile');
        await renderer.compileAsync(object, cameraSystem.camera, scene);
        if (mobileVisibleOnly) await drainGPU('compile-' + (object.name || object.type));
      } catch (e) {
        shaderCompileErrors++;
        if (!firstShaderCompileError) firstShaderCompileError = String(e?.message || e).slice(0, 180);
        console.warn('[NYC shader compile failed]', object.name || object.type, e);
        if (shaderCompileErrors === 1) reportStage('shader-compile-warning');
        if (mobileVisibleOnly) {
          diagnostic('startup-compile-failure',{object:object.name||object.type,material:object.material?.name||object.material?.type,reason:classifyGPUFailure(gl,e),lastGPUObject:lastGPUObject()});
          throw e;
        }
        // The later visible-frame pass is still attempted: a compileAsync
        // error is not proof that the actual draw cannot compile the shader.
      }
    };
    let next = 0;
    let done = 0;
    const worker = async () => {
      while (next < jobs.length) {
        const job = jobs[next++];
        for (const object of job) await compile(object);
        done++;
        if (mobileVisibleOnly) diagnostic('startup-compile-completed',{done,total:jobs.length});
        if (loadingStatus) {
          loadingStatus.textContent = `Compiling Shaders & Render Pipelines... ${Math.round((done / jobs.length) * 100)}%`;
        }
        setLoadingProgress(done / jobs.length);
      }
    };
    try { await Promise.all(Array.from({ length: COMPILE_POOL }, worker)); }
    finally {
      renderer.setMRT(savedPipeline.mrt);
      renderer.setRenderTarget(savedPipeline.target);
      if(sceneOnly){renderer.xr.enabled=savedPipeline.xr;renderer.toneMapping=savedPipeline.tone;renderer.outputColorSpace=savedPipeline.space;}
      if(mobileVisibleOnly){shadow.autoUpdate=previousShadow[0];shadow.needsUpdate=true;}
      for (const o of culled) o.frustumCulled = true;
    }
  }

  try {
    if (isIOS26) {
      reportStage('ios26-visible-scene-startup');
      if(v7Scope){
        // INT03 retry lost context inside the scene/MRT, before SSR/Bloom.
        // Warm the real scene shaders cooperatively, without a speculative postFX frame.
        reportStage('v7-staged-startup');
        cameraSystem.update(0.016,0);
        updateSceneCulling(cameraSystem.camera.position);
        const shadow=lightingSystem.sunLight.shadow;
        shadow.__NYC_V7_CAPTURE__=node=>{
          if(v7SunShadowNode&&v7SunShadowNode!==node){
            if(v7Frames?.queue.current)throw Error('V7 SunShadowNode identity changed during owned frame');
            v7ShadowPrimed=false;
          }
          v7SunShadowNode=node;
        };
        reportStage('v7-scene-pipeline-precompile');
        startupCompilation=true;
        try { await precompileShaders(true,true); await drainGPU('v7-scene-pipeline-precompile'); }
        finally {startupCompilation=false;}
        assertBootCurrent();
        if(!v7SunShadowNode || shadow.map!==v7SunShadowNode.shadowMap)throw Error('V7 original sun shadow node unavailable');
        reportStage('v7-scene-pipeline-ready');
        diagnostic('gpu-resource-census',{phase:'scene-ready-before-first-shadow',...v7TargetCensus()});
      }else if (forceWebGL2 && !useDirectRender) {
        reportStage('ios26-visible-pipeline-precompile');
        startupCompilation=true;
        try {
          // Match the initial chase camera pose before selecting representatives.
          cameraSystem.update(0.016,0);
          await withStartupViewport(renderer,new THREE.Vector2(),async()=>{
            await precompileShaders(true);
            await drainGPU('compact-pipeline-preparation');
          },diagnostic);
          // Restore the real full-size scene target before the real first frame.
          const realSize=renderer.getDrawingBufferSize(new THREE.Vector2());
          scenePass.setSize(realSize.x,realSize.y);
          resourceSnapshot('after-compact-precompile');
        } finally { startupCompilation=false; }
        reportStage('ios26-visible-pipeline-ready');
      }
    } else if (!useDirectRender) {
      reportStage('shader-compiling');
      await precompileShaders();
    }
  } catch (error) {
    if (!forceWebGL2 || isIOS26 || classifyGPUFailure(gl,error)!=='render-error') throw error;
    console.warn('[NYC] WebGL2 post-FX compilation failed; falling back to full-scene rendering', error);
    useDirectRender = true;
    renderer.setMRT(null);
    renderer.setRenderTarget(null);
    reportStage('webgl2-direct-recovery');
  }
  markInit('compile');
  resourceSnapshot('before-first-frame');
  diagnostic('first-frame-config', { timings: initTimings, shadowWidth: lightingSystem.sunLight.shadow.mapSize.x,
    shadowHeight: lightingSystem.sunLight.shadow.mapSize.y, direct: useDirectRender, ssrScale: ssrPass.resolutionScale,
    viewportWidth, viewportHeight, viewportRevision, shaderCompileErrors, firstShaderCompileError });
  reportStage(shaderCompileErrors ? 'first-frame-after-shader-warnings' : 'first-frame-pending');

  // 6. Animation Loop
  let lastTime = performance.now();
  let elapsed = 0;
  let frameCount = 0;
  let fpsTimer = 0;
  let nextPlayerSave = 0;
  let warmedUp = false; // see the first frame below
  let firstFrameReady = false;
  let waitingForFirstFrame = false;
  let blankFrames = 0;
  let unreadableFrames = 0;
  let nextResourceSample = 0;
  let fullQualityPresented = false;
  let runtimeSubmittedFrames = 0;
  const v7Clock = v7Scope ? new FixedSimulationClock() : null;
  if(v7Clock){v7Clock.restoreTick(v7Restore?.snapshotTick ?? 0);elapsed=v7Clock.tick*v7Clock.step;}
  // performance.now() may be later than the first RAF timestamp. Anchor the
  // simulation to the animation clock on admission, never the init clock.

  if (elFps) elFps.textContent = v7Scope?'--':'60';

  const drawWithRecovery = () => {
    try { drawScene(); }
    catch (error) {
      const reason=classifyGPUFailure(gl,error);
      diagnostic('first-frame-render-error',{reason,lastGPUObject:lastGPUObject(),message:String(error?.message||error)});
      if (!forceWebGL2 || useDirectRender || reason!=='render-error' || isIOS26) throw error;
      console.warn('[NYC] Post-processing render failed, trying direct WebGL2 scene', error);
      useDirectRender = true;
      renderer.setMRT(null);
      renderer.setRenderTarget(null);
      reportStage('postfx-render-recovery');
      drawScene();
    }
  };
  // Native probes call this directly: ordinary diagnostic rate limits cannot
  // suppress liveness evidence. The policy is driven by confirmed GPU frames,
  // not a JavaScript timer or the FPS label.
  Object.defineProperty(window,'__NYC_RUNTIME_HEALTH__',{value:()=>({
    frames:v7Frames?v7Frames.ledger.completed:(frameGovernor?frameGovernor.completed:runtimeSubmittedFrames),
    maintenanceUnits:runtimeMaintenanceUnits,
    phase:bootFailure?'failed':(document.hidden||runtimeState.active===false)?'paused':lightingGate?.busy?'maintenance':'running',
    completionKind:frameGovernor?'gpu-completed':'submitted-only',
    contextLost:gl?.isContextLost()??false,
    quality:useDirectRender?'compatibility-direct':'original',
    checkpoint:firstFrameReady&&!bootFailure?playerCheckpoint():null
  })});
  Object.defineProperty(window,'__NYC_RUNTIME_STOP__',{value:()=>{
    renderer.setAnimationLoop(null);frameGovernor?.close();lightingGate?.close();
    savePlayerState();showBootFailure(Error('Native runtime supervisor stopped the renderer'));
  }});
  if(v7Scope){
    v7Resources=new ResourceRegistry(v7Scope.generation);
    // Borrow the actual pinned handles. Renderer/LightingSystem remain their
    // owners. Never dispose city, shadow or post-FX resources under pressure.
    v7Resources.observe('world',{kind:'pinned',handle:scene});
    v7Resources.observe('active-hdr',{kind:'in-use',bytes:4193280,handle:lightingSystem.envRenderTarget});
    v7Resources.observe('postfx',{kind:'in-use',handle:renderPipeline});
    v7Resources.observe('audio',{kind:'audio',handle:audioSystem});
    v7Frames=new V7LiveFrames(v7Scope,gl,v7Resources);
    const servicePressure=()=>{
      if(!v7Resources.pressure||v7Resources.work||v7Resources.retired||lightingGate?.busy)return;
      // Only the disposable PMREM generator is proven rebuildable by the
      // existing LightingSystem implementation; offline HDR normally leaves none.
      const scratch=lightingSystem.pmremGenerator;
      if(scratch&&!v7Resources.items.has('pmrem-scratch'))
        v7Resources.register('pmrem-scratch',{kind:'scratch',rebuildable:true,dispose:()=>{if(lightingSystem.pmremGenerator===scratch)lightingSystem.releaseEnvironmentScratch();}});
      const result=v7Resources.trim();
      if(!result.deferred)v7Resources.clearPressure();
    };
    const setV7Input=enabled=>{
      const wasInteractive=v7Input;
      v7Input=enabled===true&&!bootFailure&&!v7Frames.closed;
      if(wasInteractive&&!v7Input){v7Intents.clear();v7Telemetry.pauseInteractive();v7ShadowPrimed=false;}
      controllerManager.resetInput();touchControls.setEnabled(v7Input);gamepadControls.setEnabled(v7Input);
      audioSystem.ready=v7Input;
      if(v7Input){
        loadingOverlay?.classList.add('hidden');setLoadingProgress(1);reportStage('scene-ready');
      } else { audioSystem.reset(); }
    };
    Object.defineProperty(window,'__NYC_V7_INPUT__',{value:setV7Input});
    Object.defineProperty(window,'__NYC_V7_RELEASE__',{value:()=>{setV7Input(false);controllerManager.resetInput();}});
    Object.defineProperty(window,'__NYC_V7_PROBE__',{value:r=>v7Frames.probe(r)});
    Object.defineProperty(window,'__NYC_V7_MAINTENANCE_UNITS__',{value:()=>runtimeMaintenanceUnits});
    Object.defineProperty(window,'__NYC_V7_RESOURCES__',{value:()=>({...v7Resources.metrics(),...v7TargetCensus(),...v7Telemetry.metrics(),
      targetFPS:frameGovernor.targetFPS,simulationDroppedMs:Math.round(v7Clock.droppedSeconds*1000),
      rendererMemory:renderer.info?.memory??null})});
    Object.defineProperty(window,'__NYC_V7_SERVICE_PRESSURE__',{value:servicePressure});
    Object.defineProperty(window,'__NYC_V7_VIEWPORT__',{value:()=>({revision:viewportRevision,width:gl.drawingBufferWidth,height:gl.drawingBufferHeight,backend:'webgl2'})});
    Object.defineProperty(window,'__NYC_V7_STOP__',{value:()=>{
      setV7Input(false);v7Frames.stop();frameGovernor.close();lightingGate?.close();renderer.setAnimationLoop(null);audioSystem.dispose();
    }});
    setV7Input(false);
    window.addEventListener('nyc-native-runtime-state',()=>{if(runtimeState.active===false)window.__NYC_V7_STOP__();});
    window.addEventListener('pagehide',()=>window.__NYC_V7_STOP__(),{once:true});
    reportStage('v7-adapter-ready');
  }
  function updateFrameHUD(currentFps){
      const activeEnt = controllerManager.getActiveEntity();
      const mode = controllerManager.activeMode;
      const mph = Math.round(Math.abs(activeEnt.speed) * 2.237);
      const altFt = Math.max(0, Math.round(activeEnt.position.y * 3.281));

      if (elFps) {
        elFps.textContent = String(currentFps);
        elFps.className = currentFps >= 50 ? 'fps-ok' : currentFps >= 30 ? 'fps-warn' : 'fps-bad';
      }
      if (elSpeed) elSpeed.textContent = String(mph);
      if (elSpeedMeter) elSpeedMeter.style.transform = `scaleX(${Math.min(1, mph / (topSpeedMph[mode] || 80))})`;
      document.body.classList.toggle('is-boosting', controllerManager.keys.boost && mph > 0);
      if (elAltitude) elAltitude.textContent = altFt.toLocaleString('en-US');
      // The street corner of the player on the follow cameras, of the camera itself on the scenic ones
      const where = cameraSystem.getActivePreset().category === 'follow' ? activeEnt.position : cameraSystem.currentPos;
      renderLocation(getLocationLabel(where.x, where.z));
  }
  renderer.setAnimationLoop((now) => {
    if (bootFailure || waitingForFirstFrame || v7Frames?.closed) return;
    if (lightingGate?.busy || (isIOS26 && document.hidden)) { v7Clock?.setActive(false,now);lastTime = now; return; }
    if (frameGovernor?.active === false) { v7Clock?.setActive(false,now);lastTime = now; return; }
    if (frameGovernor?.pending) return;
    if(v7Frames&&v7Input){
      v7Intents.flush(()=>v7Input&&!lightingGate?.busy&&!frameGovernor.pending&&!v7Frames.queue.current);
      if(lightingGate?.busy||v7Frames.closed)return;
    }
    // While native input is locked, avoid submitting another full city draw
    // between proof requests. The first fence must complete before native probes.
    if(v7Frames&&firstFrameReady&&!v7Input&&!v7Frames.request){v7Clock.setActive(false,now);return;}
    if(v7Scope)window.__NYC_V7_SERVICE_PRESSURE__?.();
    if (isIOS26 && !synchronizeViewport()) return;
    if ((firstFrameReady || v7Scope) && frameGovernor && !frameGovernor.admit(now)) return;
    // Do not submit or acknowledge GPU frames against a zero-sized initial
    // WKWebView. The observer/next frame will recover when layout arrives.
    if (!viewportAvailable && !synchronizeViewport()) return;
    const rawDt = (now - lastTime) * 0.001;
    lastTime = now;
    const dt = Math.min(Math.max(rawDt, 0.001), 0.05);
    if (!warmedUp) reportStage('first-frame-simulation');
    const simulate=(dt,elapsed)=>{
    // Update 3rd-person controllers, camera, signals, traffic & vehicle collisions, building LODs, and dynamic shadow focus
    gamepadControls.update(dt);
    controllerManager.update(dt, elapsed);
    cameraSystem.update(dt, elapsed);
    streetDetails.signalClock.value = elapsed;
    trafficSystem.update(
      dt,
      elapsed,
      cameraSystem.currentPos,
      controllerManager.getActiveEntity(),
      controllerManager.activeMode,
      cameraSystem.camera
    );
    highwayTraffic.update(dt, cameraSystem.camera, controllerManager.getActiveEntity(), controllerManager.activeMode);
    if (!document.hidden && now >= nextPlayerSave) {
      savePlayerState();
      nextPlayerSave = now + 5000;
    }
    if (boroughs.update) boroughs.update(elapsed); // Roosevelt Island Tramway cabins
    cityBlocks.update(cameraSystem.currentPos.x, cameraSystem.currentPos.z);
    if (cityBlocks.updateLights) cityBlocks.updateLights(cameraSystem.camera);
    if (streetDetails.update) streetDetails.update(cameraSystem.camera);
    lightingSystem.update(cameraSystem.currentPos);
    mapSystem.update();
    audioSystem.update(dt, elapsed, cameraSystem.camera, lightingSystem.activePresetId === 'midnight');
    if (isIOS26 || warmedUp) updateSceneCulling(cameraSystem.camera.position);
    };
    if(v7Clock){
      const stepSimulation=(step,time)=>{elapsed=time;simulate(step,time);};
      if(v7Input){if(!v7Clock.active)v7Clock.setActive(true,now);v7Clock.advance(now,stepSimulation);}
      else{v7Clock.setActive(false,now);v7Clock.stepProof(now,stepSimulation);}
    }
    else{elapsed+=dt;simulate(dt,elapsed);}

    // Render frame via TSL RenderPipeline (SSR + Bloom)
    if (!warmedUp && !isIOS26) {
      // First frame = pipeline warm-up behind the loading screen, for what precompileShaders() can't reach (the shadow
      // map passes): with frustum culling off, every visible material's pipelines compile now instead of stalling the
      // first time the camera turns towards it (one chunk / shadow stand-in per shared pipeline is enough)
      const culled = [];
      const pipelines = new Set();
      scene.traverseVisible((o) => {
        const pipeline = o.userData.sharesPipelineWith || o;
        if (pipelines.has(pipeline)) return;
        pipelines.add(pipeline);
        if (o.frustumCulled) {
          culled.push(o);
          o.frustumCulled = false;
        }
      });
      try { drawWithRecovery(); }
      finally { for (const o of culled) o.frustumCulled = true; }
      markInit('warmup');
    }
    if (!warmedUp) {
      const backend = forceWebGL2 ? 'webgl2' : 'webgpu';
      reportStage('first-frame-drawing-' + backend + (useDirectRender ? '-direct' : '-postfx'));
    }
    // OMEGA: the same owned render graph is used from cold boot through
    // interactive gameplay. Cold shadow shader variants use bounded batches;
    // warm frames retain the original cascades with explicit dependencies.
    if(v7Frames){
      try{
        const v7Work=v7Frames.begin(viewportRevision,gl.drawingBufferWidth,gl.drawingBufferHeight);
        if(!v7Work)return;
        const interactive=v7Input;
        const checkpoint=()=>{assertBootCurrent();v7Frames.queue.checkpoint(v7Work);if(bootFailure||v7Frames.closed||gl.isContextLost())throw Error('staged frame retired');};
        v7Telemetry.begin(interactive);
        const emit=stage=>{
          v7Telemetry.mark(stage);
          if(!interactive)reportStage(stage);
          else bootStage=stage;
        };
        const job=(async()=>{
          if(!v7SunShadowNode||v7SunShadowNode.shadowMap!==lightingSystem.sunLight.shadow.map)throw Error('V7 shadow graph identity mismatch');
          await stageV7OriginalFrame({renderer,scenePass,renderPipeline,THREE,sunShadowNode:v7SunShadowNode,shadowBatchSize:v7ShadowPrimed?0:64,check:checkpoint,drain:drainGPU,emit});
          checkpoint();v7ShadowPrimed=true;runtimeSubmittedFrames++;warmedUp=true;
          const state=v7Frames.frameRequest===v7Frames.request&&v7Frames.frameRequest?playerCheckpoint():null;
          const snapshot=state?{activeMode:state.activeMode,entities:state.entities,wallTime:state.savedAt,cameraPreset:cameraSystem.activePresetId,timeOfDay:lightingSystem.activePresetId,simulationClock:elapsed}:null;
          return v7Frames.finish(v7Work,()=>drainGPU('v7-staged-frame'),snapshot,v7Clock.tick);
        })();
        frameGovernor.track(job.then(result=>{
          if(result.status!=='completed'){v7Telemetry.abort();return;}
          v7Telemetry.finish();
          if(result.status==='completed'&&!firstFrameReady){firstFrameReady=true;lastGPUObject.finishStartup?.();resourceSnapshot('v7-first-completed-frame');reportStage('v7-first-gpu-completed');}
          if(interactive&&v7Input){
            const t=performance.now();
            if(t>=nextResourceSample){
              nextResourceSample=t+5000;
              diagnostic('gpu-runtime-telemetry',{...v7TargetCensus(),...v7Telemetry.metrics(),simulationDroppedMs:Math.round(v7Clock.droppedSeconds*1000)});
            }
            const fps=v7Telemetry.metrics().measuredFPS;
            if(fps!==null)updateFrameHUD(Math.round(fps));
          }
        }),error=>{v7Telemetry.abort();v7Frames.stop();showBootFailure(error);renderer.setAnimationLoop(null);});
      }catch(error){v7Telemetry.abort();v7Frames.stop();showBootFailure(error);renderer.setAnimationLoop(null);}
      return;
    }
    try {
      drawWithRecovery();
      runtimeSubmittedFrames++;
    } catch (error) {
      showBootFailure(error);
      renderer.setAnimationLoop(null);
      return;
    }
    if (!warmedUp) {
      warmedUp = true;
      markInit('firstFrame');
    }
    if (!firstFrameReady) {
      if (gl?.isContextLost()) { showBootFailure(Error('GPU context lost during first frame')); renderer.setAnimationLoop(null); return; }
      const visible = hasVisiblePixels();
      if (!blankFrames && !unreadableFrames) diagnostic('first-frame-readback', { visible, backend: backendName, canvasWidth: renderer.domElement.width, canvasHeight: renderer.domElement.height });
      if (forceWebGL2 && visible === null) {
        // Previously a null readback was treated as success, hiding the
        // loader over a potentially black WKWebView. Keep the evidence visible
        // and allow a deliberate compatibility retry instead.
        unreadableFrames++;
        if (unreadableFrames === 1) reportStage('webgl2-frame-unverifiable');
        if (unreadableFrames >= 12) {
          showBootFailure(new Error('WebGL2 首帧无法验证：画布像素读取不可用。' +
            (shaderCompileErrors ? ' 着色器预编译失败 ' + shaderCompileErrors + ' 次：' + firstShaderCompileError : '') +
            ' 请复制诊断信息后使用兼容渲染重试。'));
          renderer.setAnimationLoop(null);
        }
        return;
      }
      if (visible === false) {
        blankFrames++;
        if (blankFrames >= 3 && forceWebGL2 && !useDirectRender) {
          // In-place fallback. Do not discard geometry, locations, vehicles,
          // native input or the original HUD when an MRT/SSR pass paints black.
          useDirectRender = true;
          blankFrames = 0;
          renderer.setMRT(null);
          renderer.setRenderTarget(null);
          reportStage('black-frame-auto-recovery');
        } else if (blankFrames >= 6 && useDirectRender) {
          showBootFailure(new Error('渲染器连续输出黑色像素。' +
            (shaderCompileErrors ? ' 着色器预编译失败 ' + shaderCompileErrors + ' 次：' + firstShaderCompileError : '') +
            ' 可能是 WebGL2 着色器、深度缓冲或 GPU 上下文故障。'));
          renderer.setAnimationLoop(null);
        }
        return;
      }
      // WebGL2 may only report ready when actual nonblack framebuffer pixels
      // were read. WebGPU has no synchronous readback here, so its queue
      // completion is the separate (not pixel-verified) success condition.
      waitingForFirstFrame = true;
      const submittedViewport = viewportRevision;
      reportStage(visible === true ? 'first-frame-verified' : 'webgpu-frame-submitted');
      // WebGPU waits for its GPU queue. WebGL2 validates pixels immediately
      // after the draw when the drawing framebuffer is available.
      const queue = renderer.backend?.device?.queue;
      if (renderer.backend.isWebGPUBackend && typeof queue?.onSubmittedWorkDone !== 'function') {
        showBootFailure(new Error('WebGPU queue completion is unavailable; cannot acknowledge first frame'));
        renderer.setAnimationLoop(null);
        return;
      }
      const completed = queue && typeof queue.onSubmittedWorkDone === 'function'
        ? queue.onSubmittedWorkDone() : Promise.resolve();
      completed.then(() => {
        if (bootFailure) return;
        waitingForFirstFrame = false;
        // Resizing the canvas can retire the drawable while the GPU is busy.
        // Confirm a fresh frame for the current canvas before enabling input.
        if (!viewportAvailable || submittedViewport !== viewportRevision) return;
        firstFrameReady = true;
        lastGPUObject.finishStartup?.();
        markInit('gpu');
        fullQualityPresented = !useDirectRender;
        diagnostic('first-frame-complete', { timings: initTimings, viewportRevision, verifiedPixels: visible === true, backend: backendName, direct: useDirectRender, quality: useDirectRender ? 'compatibility-direct' : 'original' });
        resourceSnapshot('first-frame');
        console.log(`[init] ${initTimings.join(', ')}`);
        initTimings = null;
        if (loadingOverlay) loadingOverlay.classList.add('hidden');
        audioSystem.ready = true;
        setLoadingProgress(1);
        nativeGameHost?.ready(controllerManager.activeMode);
        reportStage('scene-ready');
      }).catch(error => {
        showBootFailure(error);
        renderer.setAnimationLoop(null);
      });
    }

    if (!v7Scope && firstFrameReady && frameGovernor && !frameGovernor.pending) {
      frameGovernor.track(drainGPU('runtime-frame'), error => {
        showBootFailure(error);
        renderer.setAnimationLoop(null);
      });
      if (now >= nextResourceSample) {
        nextResourceSample = now + 5000;
        resourceSnapshot('runtime');
        diagnostic('frame-governor', { targetFPS: frameGovernor.targetFPS, completed: frameGovernor.completed,
          skipped: frameGovernor.skipped, quality: fullQualityPresented && !useDirectRender ? 'original' : 'compatibility-direct' });
      }
    }
    // Telemetry uses wall time, not the clamped simulation step, so slow frames and high-refresh displays report
    // their actual frame rate (updates DOM every 250ms).
    frameCount++;
    fpsTimer += Math.max(0, rawDt);
    if (fpsTimer >= 0.25) {
      const currentFps = Math.round(frameCount / fpsTimer);
      frameCount = 0;
      fpsTimer = 0;

      updateFrameHUD(currentFps);
    }
  });
}

initApp().catch(showBootFailure);
