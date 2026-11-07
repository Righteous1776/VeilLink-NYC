import test from 'node:test';
import assert from 'node:assert/strict';
import {installNativeGameHost} from '../Engine/Scene/js/native-game-contract.js';

function setup() {
  const inputs={}; const calls=[]; const messages=[]; const events={};
  const host={
    __NYC_NATIVE_GAME_UI__:true,
    document:{
      hidden:false,
      body:{classList:{add:(...a)=>calls.push(['body',...a])}},
      addEventListener:(name,fn)=>{events['document:'+name]=fn;}
    },
    window:{
      webkit:{messageHandlers:{veillinkGame:{postMessage:m=>messages.push(m)}}},
      addEventListener:(name,fn)=>{events['window:'+name]=fn;}
    }
  };
  let mapOpen=false;
  const controller={
    activeMode:'car',
    setTouchInput:(k,v)=>{inputs[k]=v;},
    clearTouchInput:()=>{for(const k of Object.keys(inputs))inputs[k]=0;}
  };
  const api={
    controller,
    isMapOpen:()=>mapOpen,
    onMode:m=>{controller.activeMode=m;calls.push(['mode',m]);},
    onMap:o=>{mapOpen=o; calls.push(['map',o]);},
    onCameraCycle:()=>calls.push(['camera']),
    onCameraReset:()=>calls.push(['reset']),
    onHorn:()=>calls.push(['horn']),
    onTime:p=>calls.push(['time',p])
  };
  const h=installNativeGameHost(api,host);
  return {command:host.window.VeilLinkNYCGame.command, h, inputs,calls,messages,host,events};
}
const req=(kind,extra={})=>({protocol:1,kind,...extra});
test('native game host is opt-in and exposes no networking',()=>{
  assert.equal(installNativeGameHost({}, {__NYC_NATIVE_GAME_UI__:false}),null);
  const {h,messages}=setup();
  h.ready('car');h.modeChanged('person');h.mapChanged(true);
  assert.deepEqual(messages.map(x=>x.type),['nyc.ready','nyc.mode','nyc.map']);
  for(const m of messages)assert.equal(m.protocol,1);
});
test('left hand steers only, right hand controls throttle/brake with analog clamping',()=>{
  const {command,inputs}=setup();
  assert.equal(command(req('steer',{value:-0.7})),true);
  assert.equal(inputs.left,0.7);assert.equal(inputs.right,0);
  assert.equal(command(req('control',{action:'forward',value:1})),true);
  assert.equal(command(req('control',{action:'backward',value:0.5})),true);
  // Braking overrides throttle; keeping gas held is remembered but not applied.
  assert.equal(inputs.forward,0);assert.equal(inputs.backward,0.5);
  assert.equal(command(req('control',{action:'backward',value:0})),true);
  assert.equal(inputs.forward,1);assert.equal(inputs.backward,0);
  assert.equal(command(req('steer',{value:1.5})),true);
  assert.equal(inputs.left,0);assert.equal(inputs.right,1);
  assert.equal(command(req('control',{action:'forward',value:99})),true);
  assert.equal(inputs.forward,1);
  assert.equal(command(req('control',{action:'boost',value:0})),true);
  assert.equal(inputs.boost,0);
});
test('release, map, and mode changes clear held native controls and block map-driven movement',()=>{
  const {command,inputs}=setup();
  command(req('control',{action:'forward',value:1}));
  command(req('map',{open:true}));assert.equal(inputs.forward,0);
  assert.equal(command(req('control',{action:'forward',value:1})),false);
  assert.equal(command(req('steer',{value:1})),false);
  command(req('map',{open:false}));
  command(req('control',{action:'forward',value:1}));
  command(req('mode',{mode:'person'}));assert.equal(inputs.forward,0);
  command(req('release'));assert.equal(inputs.forward,0);
});
test('camera, horn and time use only allowlisted scene APIs; reject malformed inputs',()=>{
  const {command,calls}=setup();
  for(const k of ['camera','reset-camera','horn'])assert.equal(command(req(k)),true);
  assert.equal(command(req('time',{preset:'twilight'})),true);
  assert.equal(command(req('mode',{mode:'helicopter'})),true);
  assert.equal(command(req('horn')),false);
  assert.equal(command(req('control',{action:'__proto__',value:1})),false);
  assert.equal(command(req('steer',{value:NaN})),false);
  assert.equal(command(req('map',{open:'true'})),false);
  assert.equal(command(req('time',{preset:'unknown'})),false);
  assert.equal(command({protocol:2,kind:'control',action:'forward',value:1}),false);
  assert.ok(calls.some(x=>x[0]==='horn'));
});
test('no native-game control API in an ordinary browser build',()=>{
  let count=0;
  const host={__NYC_NATIVE_GAME_UI__:false,window:{},document:{body:{classList:{add:()=>count++}}}};
  assert.equal(installNativeGameHost({},host),null);
  assert.equal(count,0);
});

test('background and pagehide reset all analog controls and reject invisible movement',()=>{
  const {command,inputs,host,events}=setup();
  command(req('control',{action:'forward',value:1}));
  command(req('steer',{value:0.8}));
  host.document.hidden=true;
  events['document:visibilitychange']();
  assert.equal(inputs.forward,0);
  assert.equal(inputs.right,0.0);
  assert.equal(command(req('control',{action:'forward',value:1})),false);
  assert.equal(command(req('steer',{value:1})),false);
  host.document.hidden=false;
  assert.equal(command(req('control',{action:'forward',value:1})),true);
  events['window:pagehide']();
  assert.equal(inputs.forward,0);
});
test('native control endpoint reserves left/right exclusively for steering',()=>{
  const {command,inputs}=setup();
  assert.equal(command(req('control',{action:'left',value:1})),false);
  assert.equal(command(req('control',{action:'right',value:1})),false);
  assert.equal(command(req('steer',{value:-1})),true);
  assert.equal(inputs.left,1);
});
