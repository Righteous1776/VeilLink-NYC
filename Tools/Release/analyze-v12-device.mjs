#!/usr/bin/env node
// Offline V12 trace analysis, never certification. Node.js 22, no dependencies.
import {readFileSync,statSync} from 'node:fs';
function analyze(data, expectedSha) {
  const assert=(condition,msg)=>{if(!condition)throw new Error(msg)};
  const finite=x=>typeof x==="number"&&Number.isFinite(x)&&x>=0;
  const count=x=>Number.isSafeInteger(x)&&x>=0;
  const modes=["orbit","walk","sedan","bicycle","motorcycle","helicopter"];
  assert(/^[0-9a-f]{40}$/.test(expectedSha),"exact production SHA required");
  assert(data.schema===1&&data.device?.commit===expectedSha&&data.device.version==="0.12.0"&&data.device.bundleID==="com.zeostudio.VeilLinkNYC.nativeRC","source/version/bundle mismatch");
  assert(typeof data.candidateRuntime==="boolean","missing runtime selection");
  const t=data.deviceTrace;
  assert(t?.schema===1&&Array.isArray(t.samples)&&t.samples.length<=7200,"bad trace");
  const percent=(arr,p)=>arr.length?arr.slice().sort((a,b)=>a-b)[Math.max(0,Math.ceil(arr.length*p)-1)]:null;
  function hist(h){
    assert(Array.isArray(h?.bins)&&h.bins.length===501&&h.bins.every(count)&&count(h.count)&&h.bins.reduce((a,b)=>a+b,0)===h.count,"invalid histogram");
    const q=p=>{if(!h.count)return null;let n=0;for(let i=0;i<501;i++){n+=h.bins[i];if(n>=Math.ceil(p*h.count))return {ms:i/2,saturated:i===500}}};
    return {count:h.count,p50:q(.5),p95:q(.95),p99:q(.99),overflow:h.bins[500]};
  }
  let prior=null,seconds=0,frames=0,tickSeconds=0,ticks=0,unmeasured=0,paused=0,epochChanges=0;
  const fps=[],modeSeconds=Object.fromEntries(modes.map(m=>[m,0])),distances={},memory={},audio={samples:0,spatialEnabled:0,headTrackingRequested:0,engineRunning:0,interrupted:0,outputTypes:[]},thermal={},pressure={};
  const modeFrames=Object.fromEntries(modes.map(m=>[m,0]));
  let cpuCount=0,gpuCount=0,slowIntervals=0,continuousIntervals=0;
  for(const s of t.samples){
    assert(finite(s.elapsed)&&finite(s.duration)&&count(s.epoch)&&count(s.completed)&&count(s.submitted)&&count(s.backpressure)&&modes.includes(s.mode)&&typeof s.active==="boolean"&&typeof s.continuous==="boolean","invalid sample");
    assert(count(s.cpuCount)&&count(s.gpuCount)&&s.gpuCount<=s.cpuCount,"invalid interval frame count");
    cpuCount+=s.cpuCount;gpuCount+=s.gpuCount;
    if(prior){
      const dt=s.elapsed-prior.elapsed;
      assert(dt>0&&Math.abs(dt-s.duration)<.0001&&s.epoch>=prior.epoch&&s.completed>=prior.completed&&s.submitted>=prior.submitted&&s.backpressure>=prior.backpressure,"nonmonotonic trace");
      if(s.epoch!==prior.epoch)epochChanges++;
      const valid=s.active&&prior.active&&s.epoch===prior.epoch&&dt<=2.5;
      assert(s.continuous===valid,"continuous flag mismatch");
      if(valid){
        const delta=s.completed-prior.completed, rate=delta/dt;
        assert(finite(s.completedFPS)&&Math.abs(s.completedFPS-rate)<.0001,"FPS arithmetic mismatch");
        seconds+=dt;frames+=delta;fps.push(rate);
        continuousIntervals++;if(rate<29)slowIntervals++;
        if(s.mode===prior.mode){modeSeconds[s.mode]+=dt;modeFrames[s.mode]+=delta}
        if(count(s.tick)&&count(prior.tick)&&s.tick>=prior.tick){tickSeconds+=dt;ticks+=s.tick-prior.tick}
      }else{unmeasured+=dt;if(!s.active||!prior.active)paused+=dt;assert(s.completedFPS==null,"invalid FPS across gap")}
    }else{assert(s.duration===0&&!s.continuous&&s.completedFPS==null,"invalid initial interval");unmeasured+=s.elapsed}
    for(const key of ["headroom","footprint","metalAllocated","cacheBytes"]){
      const v=s[key];if(v==null)continue;assert(count(v),"invalid memory field");
      const m=memory[key]??{minBytes:v,maxBytes:v,samples:0};m.minBytes=Math.min(m.minBytes,v);m.maxBytes=Math.max(m.maxBytes,v);m.samples++;memory[key]=m;
    }
    assert(count(s.thermal),"invalid thermal");thermal[s.thermal]=(thermal[s.thermal]??0)+1;
    if(s.pressure!=null){assert(count(s.pressure),"invalid pressure");pressure[s.pressure]=(pressure[s.pressure]??0)+1}
    for(const [mode,dist] of Object.entries(s.travelMeters??{})){assert(modes.includes(mode)&&finite(dist)&&dist>=(distances[mode]??0),"invalid movement");distances[mode]=dist}
    if(s.audio){
      const a=s.audio;
      assert(a.epoch===s.epoch&&Array.isArray(a.outputTypes)&&a.outputTypes.every(x=>typeof x==="string"&&x.length<=128)&&["routeSpatial","headTrackingRequested","engineRunning","wanted","interrupted"].every(k=>typeof a[k]==="boolean"),"invalid audio");
      audio.samples++;audio.spatialEnabled+=Number(a.routeSpatial);audio.headTrackingRequested+=Number(a.headTrackingRequested);audio.engineRunning+=Number(a.engineRunning);audio.interrupted+=Number(a.interrupted);audio.outputTypes=[...new Set([...audio.outputTypes,...a.outputTypes])].sort();
    }
    prior=s;
  }
  const cpu=hist(t.cpu),gpu=hist(t.gpu);assert(cpu.count>=cpuCount&&gpu.count>=gpuCount&&gpu.count<=cpu.count,"histogram count mismatch");
  const modePerformance=Object.fromEntries(modes.map(m=>[m,{seconds:modeSeconds[m],frames:modeFrames[m],weightedFPS:modeSeconds[m]>0?modeFrames[m]/modeSeconds[m]:null}]));
  const evidenceCoverage={activeSeconds:seconds,continuousIntervals,slowIntervalsBelow29FPS:slowIntervals,validGPUTimingFraction:cpu.count?gpu.count/cpu.count:null};
  return {schema:1,modePerformance,evidenceCoverage,sourceSha:expectedSha,device:{model:data.device.model,systemVersion:data.device.systemVersion,physicalMemory:data.device.physicalMemory},runtime:data.candidateRuntime?"candidate":"legacy",sampleCount:t.samples.length,recording:t.recording,capacityReached:t.capacityReached,elapsedSeconds:prior?.elapsed??0,continuousSeconds:seconds,unmeasuredSeconds:unmeasured,inactiveEndpointSeconds:paused,epochChanges,completedFrames:frames,weightedFPS:seconds?frames/seconds:null,intervalFPS:{p05:percent(fps,.05),p50:percent(fps,.5),p95:percent(fps,.95)},cpu,gpu,simulation:{sampledSeconds:tickSeconds,ticks,observedTicksPerSecond:tickSeconds?ticks/tickSeconds:null},modeSeconds,observedTravelMeters:distances,memory,thermalSampleCounts:thermal,pressureSampleCounts:pressure,audio,manualReviewRequired:true,physicalDeviceCertified:false,releaseAllowed:false,limitations:["Trace is self-reported; device identity/signing and audio perception need independent verification.","FPS uses valid continuous intervals only; per-mode rates use matching endpoint modes, not exact transition timing. Below-29FPS intervals are diagnostic, not an automatic fail. GPU timing coverage uses valid histogram counts.","Histograms include partial intervals, upper 0.5ms buckets, 250ms overflow. Memory values overlap and must not be summed.","No automatic PASS for travel, fault recovery, full architecture matrix, AirPods or release."]};
}
function selfTest(analyze){
  const sha="a".repeat(40),bins=Array(501).fill(0);bins[10]=30;
  const sample={elapsed:0,duration:0,epoch:1,active:true,continuous:false,phase:"running",mode:"walk",completed:0,submitted:0,backpressure:0,tick:0,cpuCount:0,gpuCount:0,thermal:0,travelMeters:{}};
  const fixture={schema:1,device:{commit:sha,version:"0.12.0",bundleID:"com.zeostudio.VeilLinkNYC.nativeRC",model:"fixture",systemVersion:"fixture"},candidateRuntime:true,deviceTrace:{schema:1,recording:false,capacityReached:false,cpu:{bins,count:30},gpu:{bins,count:30},samples:[sample,{...sample,elapsed:1,duration:1,continuous:true,completed:30,submitted:30,completedFPS:30,tick:60,cpuCount:30,gpuCount:30,footprint:123,travelMeters:{walk:3}},{...sample,elapsed:9,duration:8,epoch:2,active:false,completed:30,submitted:30,tick:60,travelMeters:{walk:3}}]}};
  const a=analyze(fixture,sha);if(a.weightedFPS!==30||a.continuousSeconds!==1||a.unmeasuredSeconds!==8||a.cpu.p99.ms!==5||a.simulation.observedTicksPerSecond!==60||a.releaseAllowed!==false||a.memory.footprint.maxBytes!==123||a.modePerformance.walk.weightedFPS!==30||a.modePerformance.sedan.weightedFPS!==null||a.evidenceCoverage.validGPUTimingFraction!==1||a.evidenceCoverage.continuousIntervals!==1)throw Error("fixture mismatch");
  for(const mutate of [x=>x.device.commit="b".repeat(40),x=>x.deviceTrace.samples[1].completedFPS=60,x=>x.deviceTrace.samples[2].continuous=true,x=>x.deviceTrace.cpu.count=31]){
    const bad=JSON.parse(JSON.stringify(fixture));mutate(bad);let rejected=false;try{analyze(bad,sha)}catch{rejected=true}if(!rejected)throw Error("invalid trace accepted");
  }
  return "Device QA analyzer self-test PASS: weighted FPS, gaps, tick rate, histogram, memory, stale SHA and invalid samples.";
}
if(process.argv[2]==='--self-test'){console.log(selfTest(analyze));}else{
 const [file,sha]=process.argv.slice(2);if(!file||!sha)throw Error('Usage: node analyze-v12-device.mjs blackbox.json exact-build-sha');if(statSync(file).size>64*1024*1024)throw Error('input exceeds 64 MiB');console.log(JSON.stringify(analyze(JSON.parse(readFileSync(file,'utf8')),sha),null,2));
}
