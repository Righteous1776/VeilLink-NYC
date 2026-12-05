// Standalone real r187 post-processing control, not a gameplay test.
import * as THREE from 'three/webgpu';
import {pass,mrt,output,normalView,positionView,metalness,roughness,vec2,smoothstep} from 'three/tsl';
import {ssr} from 'three/addons/tsl/display/SSRNode.js';
import {createPostProcessing} from '../Engine/Scene/js/post-processing.js';
window.nycRendererProbe = async ({compactFirst,emptyFirst}) => {
 const renderer=new THREE.WebGPURenderer({forceWebGL:true,antialias:true,reversedDepthBuffer:false});
 renderer.setSize(844,390);
 document.body.appendChild(renderer.domElement);
 await renderer.init();
 const gl=renderer.backend.gl;
 if(!gl||gl.isContextLost())throw Error('No WebGL2 control backend');
 const scene=new THREE.Scene(), camera=new THREE.PerspectiveCamera(60,844/390,0.1,500);
 camera.position.set(4,3,5);camera.lookAt(0,0,0);
 scene.background=new THREE.Color(0x334455);
 const floor=new THREE.Mesh(new THREE.PlaneGeometry(20,20),new THREE.MeshStandardNodeMaterial({color:0x999999,metalness:0.8,roughness:0.25}));
 floor.rotation.x=-Math.PI/2;floor.position.y=-0.5;scene.add(floor);
 const cube=new THREE.Mesh(new THREE.BoxGeometry(1,1,1),new THREE.MeshStandardNodeMaterial({color:0xff8833,metalness:0.4,roughness:0.2}));
 scene.add(cube,new THREE.HemisphereLight(0xffffff,0x555555,2));
 const sun=new THREE.DirectionalLight(0xffffff,3);sun.position.set(3,4,5);scene.add(sun);
  const scenePass = pass(scene, camera);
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
    camera: camera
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

 const rows=[];
 const drain=async(label)=>{
   const fence=gl.fenceSync(gl.SYNC_GPU_COMMANDS_COMPLETE,0);
   if(!fence)throw Error('fence allocation failed '+label);
   gl.flush();const started=performance.now();
   try{for(;;){const state=gl.clientWaitSync(fence,0,0);
     if(state===gl.ALREADY_SIGNALED||state===gl.CONDITION_SATISFIED)break;
     if(state===gl.WAIT_FAILED||gl.isContextLost()||performance.now()-started>20000)throw Error('fence failed '+label);
     await new Promise(r=>setTimeout(r,16));
   }}finally{gl.deleteSync(fence)}
 };
 async function draw(label,w,h,visible){
   renderer.setSize(w,h,false);
   camera.aspect=w/h;camera.updateProjectionMatrix();scene.visible=visible;
   const started=performance.now();
   renderPipeline.render();
   if(gl.isContextLost())throw Error('context lost '+label);
   const errors=[];for(let i=0;i<8;i++){const e=gl.getError();if(!e)break;errors.push(e);}
   if(errors.length)throw Error('GL error '+label+' '+errors);
   const data=new Uint8Array(w*h*4);
   // Read before yielding: WebGL defaults to preserveDrawingBuffer=false.
   const previous=gl.getParameter(gl.READ_FRAMEBUFFER_BINDING);
   try{
     gl.bindFramebuffer(gl.READ_FRAMEBUFFER,null);gl.readBuffer(gl.BACK);
     gl.readPixels(0,0,w,h,gl.RGBA,gl.UNSIGNED_BYTE,data);
     if(gl.getError()!==gl.NO_ERROR)throw Error('readback '+label);
   }finally{gl.bindFramebuffer(gl.READ_FRAMEBUFFER,previous)}
   await drain(label);
   let visiblePixels=0,hash=2166136261;
   for(let i=0;i<data.length;i+=4){if(data[i]+data[i+1]+data[i+2]>18)visiblePixels++;
     for(let j=0;j<4;j++){hash^=data[i+j];hash=Math.imul(hash,16777619)>>>0;}
   }
   rows.push({label,w,h,visible,visiblePixels,hash,elapsedMs:Math.round(performance.now()-started),memory:{...renderer.info.memory}});
   if(visible&&visiblePixels===0)throw Error('black rendered control');
 }
 try{
   if(compactFirst)await draw('compact',64,64,!emptyFirst);
   await draw('full-1',844,390,true);
   await draw('full-2',844,390,true);
   return {rows,three:THREE.REVISION,backend:'WebGL2',limits:{samples:gl.getParameter(gl.MAX_SAMPLES),attachments:gl.getParameter(gl.MAX_COLOR_ATTACHMENTS)}};
 }finally{scene.traverse(o=>{o.geometry?.dispose();o.material?.dispose()});renderPipeline.dispose();renderer.dispose();}
};
