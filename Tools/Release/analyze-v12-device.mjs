#!/usr/bin/env node
// Offline V12 trace analysis, never certification. Node.js 22, no dependencies.
import {readFileSync,statSync} from 'node:fs';
function analyze(data, expectedSha) {
  const assert=(condition,msg)=>{if(!condition)throw new Error(msg)};
  const finite=x=>typeof x==="number"&&Number.isFinite(x)&&x>=0;
  const count=x=>Number.isSafeInteger(x)&&x>=0;
  const modes=["orbit","walk","sedan","bicycle","motorcycle","helicopter"];
  assert(/^[0-9a-f]{40}$/.test(expectedSha),"exact production SHA required");
  assert(data.schema===1&&data.device?.commit===expectedSha&&data.device.version==="0.14.0"&&data.device.bundleID==="com.zeostudio.VeilLinkNYC.nativeRC","source/version/bundle mismatch");
  assert(typeof data.candidateRuntime==="boolean","missing runtime selection");
  const t=data.deviceTrace;
  assert(t?.schema===1&&Array.isArray(t.samples)&&t.samples.length<=7200,"bad trace");
  const percent=(arr,p)=>arr.length?arr.slice().sort((a,b)=>a-b)[Math.max(0,Math.ceil(arr.length*p)-1)]:null;
  function hist(h){
    assert(Array.isArray(h?.bins)&&h.bins.length===501&&h.bins.every(count)&&count(h.count)&&h.bins.reduce((a,b)=>a+b,0)===h.count,"invalid histogram");
    const q=p=>{if(!h.count)return null;let n=0;for(let i=0;i<501;i++){n+=h.bins[i];if(n>=Math.ceil(p*h.count))return {ms:i/2,saturated:i===500}}};
    return {count:h.count,p50:q(.5),p95:q(.95),p99:q(.99),overflow:h.bins[500]};
  }
  function renderPasses(d,limit=1024){
    const normal=d.normal??[];
    assert(Array.isArray(normal)&&normal.length<=limit,"invalid render evidence ring");
    const samples=new Map();
    const timings=["gpuCommandMS","shadowCPUms","sceneCPUms","compositeCPUms"];
    const shadow=["shadowConsidered","shadowCulled","shadowDraws","shadowTriangles","shadowMass"];
    const mesh=["meshDraws","meshPipelineChanges","meshFrustumCulled","meshFrustumTriangles"];
    for(const event of normal){
      if(event?.epoch!==d.epoch||!["v15RenderPass","v15RenderCulling","v15RenderMesh"].includes(event.kind)
        ||!event.detail?.startsWith("receipt="))continue;
      assert(event.detail.length<=320,"invalid render detail length");
      const fields=Object.fromEntries(event.detail.split(" ").map(field=>field.split("=")));
      const receipt=Number(fields.receipt);
      assert(count(receipt)&&receipt>0,"invalid render evidence receipt");
      const sample=samples.get(receipt)??{receipt};
      assert(sample[event.kind]==null,"duplicate render evidence");
      const group={};
      for(const key of event.kind==="v15RenderPass"?timings:event.kind==="v15RenderCulling"?shadow:mesh){
        const raw=fields[key];
        const value=raw==="unavailable"&&event.kind==="v15RenderPass"?null:Number(raw);
        assert(typeof raw==="string"&&raw.length>0&&(event.kind==="v15RenderPass"?value===null||finite(value):count(value)),
          "invalid render pass value: "+key);
        group[key]=value;
      }
      if(event.kind==="v15RenderCulling"){
        assert(["true","false"].includes(fields.meshCullEnabled)&&group.shadowConsidered===group.shadowCulled+group.shadowDraws,
          "inconsistent render culling counts");
        group.meshCullEnabled=fields.meshCullEnabled==="true";
      }else if(event.kind==="v15RenderPass"){
        assert(["true","false"].includes(fields.visualFault)&&["true","false"].includes(fields.massingContinuity)
          &&["none","obstacles","crossing"].includes(fields.actorRejected),"invalid render fault flags");
        group.visualFault=fields.visualFault==="true";
        group.massingContinuity=fields.massingContinuity==="true";
        group.actorRejected=fields.actorRejected;
      }
      sample[event.kind]=group;
      samples.set(receipt,sample);
    }
    const complete=[];
    for(const s of samples.values()){
      if(!s.v15RenderPass||!s.v15RenderCulling||!s.v15RenderMesh)continue;
      if(!s.v15RenderCulling.meshCullEnabled){
        assert(s.v15RenderMesh.meshFrustumCulled===0&&s.v15RenderMesh.meshFrustumTriangles===0,
          "disabled mesh cull rejected geometry");
      }
      complete.push({receipt:s.receipt,...s.v15RenderPass,...s.v15RenderCulling,...s.v15RenderMesh});
    }
    return {epoch:d.epoch,incompleteSamples:samples.size-complete.length,
      samples:complete.sort((a,b)=>a.receipt-b.receipt),gpuPassTimestampsAvailable:false};
  }
  // Epoch-scoped liveness evidence is independent of optional QA
  // recording, continuous FPS and actual physical-display certification.
  function runtimeHealth(d){
    if(d==null)return null;
    assert(count(d.epoch),"invalid runtime diagnostic epoch");
    const sourceCommit=d.sourceCommit??null;
    assert(sourceCommit===null||(typeof sourceCommit==="string"&&/^[0-9a-f]{40}$/.test(sourceCommit)),
      "invalid diagnostic source commit");
    const events=d.critical??[];
    assert(Array.isArray(events)&&events.length<=128,"invalid runtime critical events");
    let lastSequence=0;
    const relevant=[];
    for(const e of events){
      assert(typeof e?.kind==="string"&&e.kind.length<=40&&typeof e.detail==="string"&&e.detail.length<=320&&count(e.elapsedMS),"invalid critical event");
      if(e.sequence!=null){
        assert(count(e.sequence)&&e.sequence>lastSequence,"nonmonotonic critical event sequence");lastSequence=e.sequence;
      }
      if(e.epoch!=null)assert(count(e.epoch)&&e.epoch<=d.epoch,"invalid critical event epoch");
      if(e.epoch===d.epoch&&["presentationGap","presentationRecovered"].includes(e.kind))relevant.push({kind:e.kind,sequence:e.sequence??null,elapsedMS:e.elapsedMS,detail:e.detail});
    }
    const f=d.firstFault;
    let fault=null;
    if(f!=null){
      assert(f.kind==="phase"&&typeof f.detail==="string"&&f.detail.length<=320&&count(f.elapsedMS),"invalid runtime first fault");
      if(f.epoch!=null)assert(count(f.epoch)&&f.epoch<=d.epoch,"invalid first fault epoch");
      const detail=f.detail;
      // Classify only exact authored diagnostic prefixes. A historical
      // reported fault is not proof of causality or the current state.
      const domain=detail.startsWith("failed render starvation kind=noDraw")?"draw-callback":
        detail.startsWith("failed render starvation kind=noSubmission")?"render-submission":
        /^failed GPU receipt=\d+ no completion/.test(detail)||detail.startsWith("failed GPU no completion")?"gpu-completion":
        detail.startsWith("failed SimulationHost no published progress")?"simulation-snapshot":
        detail.startsWith("failed monitored streaming IO")?"streaming-io":
        detail.startsWith("failed resume: no qualifying current-epoch GPU proof")?"resume-proof":
        detail==="failed startup deadline; no qualifying frame"?"startup-deadline":"unclassified";
      fault={domain,epoch:f.epoch??null,elapsedMS:f.elapsedMS,detail};
    }
    function startupFrame(record){
      if(record==null)return null;
      const {epoch,receipt,elapsedMS,scene}=record;
      assert(count(epoch)&&epoch<=d.epoch&&count(receipt)&&receipt>0&&finite(elapsedMS)
        &&["urban","sparse-land","airborne-land","interior"].includes(scene),"invalid startup frame evidence");
      return {epoch,receipt,elapsedMS,scene};
    }
    const startup={clockOrigin:"render-session",gpuCompletion:startupFrame(d.startupGPUCompletion),
      drawablePresentation:startupFrame(d.startupPresentation)};
    const rendering=renderPasses(d);
    const h=d.presentationHealth;
    if(h==null)return {epoch:d.epoch,sourceCommit,firstFault:fault,startup,rendering,presentationHealth:null,displayState:"unknown",physicalDeviceCertified:false};
    const keys=["epoch","revision","registered","successfulGPU","observed","rejected","evicted","cancelled","episodes","recoveries","completedSincePresentation","pending"];
    assert(keys.every(k=>count(h[k]))&&h.epoch===d.epoch,"invalid presentation health counters or epoch");
    assert(h.successfulGPU<=h.registered&&h.observed<=h.registered&&h.evicted<=h.registered&&h.cancelled<=h.registered&&h.recoveries<=h.episodes&&h.completedSincePresentation<=h.successfulGPU&&h.pending<=64&&typeof h.gapActive==="boolean","invalid presentation health bounds");
    assert(h.gapActive?h.episodes>h.recoveries:h.episodes===h.recoveries,"invalid presentation episode state");
    assert(h.observed>0?(count(h.lastPresentedFrame)&&h.lastPresentedFrame>0&&finite(h.lastPresentationUptime)):(h.lastPresentedFrame==null&&h.lastPresentationUptime==null),"invalid last presentation receipt");
    assert(h.successfulGPU>0?finite(h.lastGPUCompletionUptime):h.lastGPUCompletionUptime==null,"invalid last GPU completion time");
    assert(relevant.filter(e=>e.kind==="presentationGap").length<=h.episodes&&relevant.filter(e=>e.kind==="presentationRecovered").length<=h.recoveries,"presentation events exceed lifetime counters");
    return {epoch:d.epoch,sourceCommit,firstFault:fault,startup,rendering,presentationHealth:{registered:h.registered,successfulGPU:h.successfulGPU,observed:h.observed,rejected:h.rejected,evicted:h.evicted,cancelled:h.cancelled,pending:h.pending,episodes:h.episodes,recoveries:h.recoveries,gapActive:h.gapActive,completedSincePresentation:h.completedSincePresentation,callbackCoverage:h.registered?h.observed/h.registered:null,lastPresentedFrame:h.lastPresentedFrame??null,events:relevant},displayState:"unknown",physicalDeviceCertified:false};
  }
  const liveness=runtimeHealth(data.diagnostics);
  assert(liveness?.sourceCommit==null||liveness.sourceCommit===expectedSha,"active diagnostic source mismatch");
  // Historical diagnostic copies can span launches/builds and contain
  // overlapping rings. Count immutable event identities, never sum the
  // same snapshot's counters across latest/segment copies or across epochs.
  function retainedArchive(a){
    if(a==null)return null;
    const uuid=x=>typeof x==="string"&&/^[0-9a-f]{8}(?:-[0-9a-f]{4}){3}-[0-9a-f]{12}$/i.test(x);
    const validKind=x=>x==="latest"||x==="segment";
    assert(a.schema===1&&a.scope==="retained archive copies; not complete session history","invalid archive scope");
    assert(["payloadBudget","fileBudget","recognizedFiles","inspectedFiles","omittedByFileLimit","omittedByByteLimit","payloadBytes"].every(k=>count(a[k])),"invalid archive counters");
    assert(a.fileBudget===25&&a.payloadBudget<=8*1024*1024&&a.payloadBytes<=a.payloadBudget,"invalid archive budgets");
    assert(Array.isArray(a.copies)&&Array.isArray(a.issues)&&a.inspectedFiles<=a.fileBudget&&a.inspectedFiles===a.copies.length+a.issues.length&&a.recognizedFiles===a.inspectedFiles+a.omittedByFileLimit,"archive inventory mismatch");
    assert(a.omittedByFileLimit===Math.max(0,a.recognizedFiles-a.fileBudget),"archive file omission mismatch");
    assert(a.directoryError==null||["invalid archive directory","archive directory unavailable"].includes(a.directoryError),"invalid archive directory error");
    if(a.directoryError!=null)assert(a.recognizedFiles===0&&a.inspectedFiles===0,"archive directory error with inventory");
    const complete=a.directoryError==null&&a.omittedByFileLimit===0&&a.omittedByByteLimit===0&&a.issues.length===0&&a.copies.length===a.recognizedFiles;
    assert(a.complete===complete,"archive completeness mismatch");
    const keys=new Set(),sessions=new Map();
    const claim=(c)=>{
      assert(uuid(c.session)&&validKind(c.kind)&&(c.kind==="latest"?(c.epoch==null||count(c.epoch)):count(c.epoch)),"invalid archive copy identity");
      const key=c.session.toLowerCase()+":"+c.kind+":"+(c.kind==="latest"?"projection":c.epoch);
      assert(!keys.has(key),"duplicate archive copy identity");keys.add(key);
    };
    let budgetIssues=0,payload=0;
    for(const issue of a.issues){
      claim(issue);
      assert(["payload budget","invalid, unreadable or mismatched archive copy"].includes(issue.reason),"invalid archive issue");
      if(issue.reason==="payload budget"){assert(count(issue.epoch),"invalid omitted payload identity");budgetIssues++;}
    }
    assert(a.omittedByByteLimit===budgetIssues,"archive byte omission mismatch");
    for(const c of a.copies){
      claim(c);
      assert(count(c.epoch)&&count(c.sequence)&&count(c.payloadBytes)&&c.payloadBytes>0&&c.payloadBytes<=2*1024*1024,"invalid archive copy counters");
      payload+=c.payloadBytes;
      const d=c.snapshot;
      assert(d?.session===c.session&&d.epoch===c.epoch,"archive snapshot identity mismatch");
      assert(Array.isArray(d.normal)&&d.normal.length<=1024&&Array.isArray(d.critical)&&d.critical.length<=128,"invalid archive event rings");
      assert(count(d.droppedNormal)&&count(d.droppedCritical)&&count(d.staleCallbacks),"invalid archive drop counters");
      const health=runtimeHealth(d);
      const key=c.session.toLowerCase();
      const state=sessions.get(key)??{session:c.session,sourceCommit:null,sourceBoundCopies:0,epochs:new Set(),copies:0,events:new Map(),unsequencedOccurrences:0,firstFault:null,firstFaultSequence:null,maxDroppedNormal:0,maxDroppedCritical:0,maxStaleCallbacks:0,epochHealth:new Map()};
      if(health.sourceCommit!==null){
        assert(state.sourceCommit===null||state.sourceCommit===health.sourceCommit,"conflicting archive source attribution");
        assert(data.diagnostics?.session?.toLowerCase()!==key||health.sourceCommit===expectedSha,
          "active-session archive source mismatch");
        state.sourceCommit=health.sourceCommit;
        state.sourceBoundCopies++;
      }
      state.copies++;state.epochs.add(c.epoch);
      state.maxDroppedNormal=Math.max(state.maxDroppedNormal,d.droppedNormal);
      state.maxDroppedCritical=Math.max(state.maxDroppedCritical,d.droppedCritical);
      state.maxStaleCallbacks=Math.max(state.maxStaleCallbacks,d.staleCallbacks);
      function include(e){
        assert(typeof e?.kind==="string"&&e.kind.length<=40&&typeof e.detail==="string"&&e.detail.length<=320&&count(e.elapsedMS),"invalid archive event");
        if(e.epoch!=null)assert(count(e.epoch)&&e.epoch<=d.epoch,"invalid archive event epoch");
        if(e.sequence==null){state.unsequencedOccurrences++;return;}
        assert(count(e.sequence)&&e.sequence>0,"invalid archive event sequence");
        const value={kind:e.kind,detail:e.detail,elapsedMS:e.elapsedMS,epoch:e.epoch??null};
        const previous=state.events.get(e.sequence);
        assert(!previous||JSON.stringify(previous)===JSON.stringify(value),"conflicting archive event identity");
        state.events.set(e.sequence,value);
      }
      for(const ring of [d.normal,d.critical]){
        let last=0;
        for(const e of ring){
          include(e);
          if(e.sequence!=null){assert(e.sequence>last,"nonmonotonic archive ring");last=e.sequence;}
        }
      }
      if(d.firstFault!=null){
        include(d.firstFault);
        const seq=d.firstFault.sequence??null;
        // The first fault is session-wide, including faults from an older epoch.
        if(state.firstFault!=null)assert(JSON.stringify(state.firstFault)===JSON.stringify(health.firstFault)&&state.firstFaultSequence===seq,"conflicting archive first fault");
        state.firstFault=health.firstFault;state.firstFaultSequence=seq;
      }
      const sequence=Math.max(d.normal.at(-1)?.sequence??0,d.critical.at(-1)?.sequence??0,d.firstFault?.sequence??0);
      assert(sequence===c.sequence,"archive sequence mismatch");
      // R80 adds exact source-byte CRC metadata and per-copy coverage.
      // Raw source bytes are not embedded, so verify the shape only for CRC;
      // independently recompute the coverage from the actual snapshot.
      if(c.sourceCRC32!=null||c.sourceBytes!=null||c.sequenceCoverage!=null){
        assert(typeof c.sourceCRC32==="string"&&/^[0-9a-f]{8}$/.test(c.sourceCRC32)&&count(c.sourceBytes)&&c.sourceBytes>0&&c.sourceBytes<=2*1024*1024,"invalid archive source metadata");
        const events=[...d.normal,...d.critical,...(d.firstFault?[d.firstFault]:[])];
        const numbers=events.flatMap(e=>e.sequence==null?[]:[e.sequence]);
        const distinct=[...new Set(numbers)].sort((x,y)=>x-y);
        const coverage=c.sequenceCoverage;
        assert(coverage!=null&&(coverage.first??null)===(distinct[0]??null)&&(coverage.last??null)===(distinct.at(-1)??null)
          &&coverage.uniqueNumbered===distinct.length&&coverage.unnumbered===events.length-numbers.length
          &&coverage.duplicateOccurrences===numbers.length-distinct.length
          &&coverage.interiorMissing===(distinct.length?distinct.at(-1)-distinct[0]+1-distinct.length:0),"archive per-copy sequence coverage mismatch");
      }
      // Keep only the latest presentation revision per epoch, not sums of
      // cumulative counters or multiple projections of the same receipt.
      if(d.presentationHealth!=null){
        const prior=state.epochHealth.get(d.epoch);
        // Ring members can roll out even when the presentation counters do
        // not change. Their immutable union is already held in state.events.
        const {events:ignoredEvents,...counters}=health.presentationHealth;
        const revision={revision:d.presentationHealth.revision,...counters};
        if(prior==null||revision.revision>prior.revision){
          state.epochHealth.set(d.epoch,revision);
        }else if(revision.revision===prior.revision){
          assert(JSON.stringify(prior)===JSON.stringify(revision),"conflicting archive presentation revision");
        }
      }
      sessions.set(key,state);
    }
    assert(payload===a.payloadBytes,"archive payload sum mismatch");
    const rows=[...sessions.values()].sort((x,y)=>x.session.localeCompare(y.session)).map(state=>{
      const sequences=[...state.events.keys()].sort((x,y)=>x-y);
      let internalUncoveredSequences=0;
      for(let i=1;i<sequences.length;i++)internalUncoveredSequences+=sequences[i]-sequences[i-1]-1;
      const renderByEpoch=new Map();
      for(const sequence of sequences){
        const event=state.events.get(sequence);
        if(event.epoch===null||!["v15RenderPass","v15RenderCulling","v15RenderMesh"].includes(event.kind)
          ||!event.detail.startsWith("receipt="))continue;
        if(!renderByEpoch.has(event.epoch))renderByEpoch.set(event.epoch,[]);
        renderByEpoch.get(event.epoch).push(event);
      }
      return {session:state.session,sourceCommit:state.sourceCommit,sourceBoundCopies:state.sourceBoundCopies,
        copies:state.copies,epochs:[...state.epochs].sort((x,y)=>x-y),
        distinctSequencedEvents:sequences.length,unsequencedOccurrences:state.unsequencedOccurrences,
        firstObservedSequence:sequences[0]??null,lastObservedSequence:sequences.at(-1)??null,
        internalUncoveredSequences,maxDroppedNormal:state.maxDroppedNormal,maxDroppedCritical:state.maxDroppedCritical,
        maxStaleCallbacks:state.maxStaleCallbacks,firstFault:state.firstFault,
        retainedPresentationEvents:sequences.filter(seq=>["presentationGap","presentationRecovered"].includes(state.events.get(seq).kind)).map(seq=>({sequence:seq,...state.events.get(seq)})),
        presentationByEpoch:[...state.epochHealth.entries()].sort((x,y)=>x[0]-y[0]).map(([epoch,value])=>({epoch,...value})),
        renderingByEpoch:[...renderByEpoch.entries()].sort((a,b)=>a[0]-b[0])
          .map(([epoch,normal])=>renderPasses({epoch,normal},5*1024))};
    });
    return {scope:a.scope,completeRetainedInventory:complete,recognizedFiles:a.recognizedFiles,
      validCopies:a.copies.length,invalidOrOmittedCopies:a.issues.length+a.omittedByFileLimit,
      omittedByByteLimit:a.omittedByByteLimit,omittedByFileLimit:a.omittedByFileLimit,
      declaredPayloadBytes:payload,sourceChecksumStatus:"reported only; original source bytes not included",directoryError:a.directoryError??null,issues:a.issues,
      sessions:rows,buildAttribution:"recorded per copy when available",lifetimeCoverageCertified:false,physicalDeviceCertified:false};
  }
  const archive=retainedArchive(data.diagnosticsArchive);
  let prior=null,seconds=0,frames=0,tickSeconds=0,ticks=0,unmeasured=0,paused=0,epochChanges=0;
  const presentationTimeline=[];
  let windowIntervals=0,windowLong=0,windowMissed=0;
  const fps=[],modeSeconds=Object.fromEntries(modes.map(m=>[m,0])),distances={},memory={},audio={samples:0,spatialEnabled:0,headTrackingRequested:0,engineRunning:0,interrupted:0,outputTypes:[]},thermal={},pressure={};
  const modeFrames=Object.fromEntries(modes.map(m=>[m,0]));
  let cpuCount=0,gpuCount=0,slowIntervals=0,continuousIntervals=0;
  const perf={samples:0,resourceSamples:0,lowPowerSeconds:0,thermalSeconds:{},targetSeconds:{},resource:{},battery:{knownSamples:0,unpluggedSeconds:0,netUnpluggedPercentagePoints:0,chargingOrUnknownIntervals:0},denials:{allocationMax:null,ioMax:null},tuning:{samples:0,profiles:{},reasons:{},deferredFramesMax:null,retrySkippedTicksMax:null}};
  const resourceKeys=["nearCPU","coarseCPU","nearGPU","coarseGPU","hdr","shadow","metalAllocated","headroom","nearBudget","pendingIO"];
  function range(key,v){const m=perf.resource[key]??{min:v,max:v,samples:0};m.min=Math.min(m.min,v);m.max=Math.max(m.max,v);m.samples++;perf.resource[key]=m;}
  function optionalPerf(s,p){
    assert(p&&count(p.targetFPS)&&p.targetFPS>=1&&p.targetFPS<=240&&typeof p.lowPowerMode==="boolean","invalid PERF10 cadence");
    assert(p.batteryLevel==null||(finite(p.batteryLevel)&&p.batteryLevel<=1),"invalid PERF10 battery");
    assert(p.batteryState==null||[1,2,3].includes(p.batteryState),"invalid PERF10 battery state");
    assert(["leasedBytes","ioBytes","unfinishedIO","allocationDenied","ioDenied"].every(k=>count(p[k])),"invalid PERF10 ledger");
    assert((p.resource==null)===(p.resourceAgeSeconds==null),"invalid PERF10 resource age");
    if(p.resource!=null){
      const r=p.resource;
      assert(finite(p.resourceAgeSeconds)&&p.resourceAgeSeconds<=2.5&&r.epoch===s.epoch&&finite(r.timestamp)&&resourceKeys.every(k=>count(r[k])),"invalid PERF10 resource");
      if(s.metalAllocated!=null)assert(s.metalAllocated===r.metalAllocated,"PERF10 Metal mismatch");
      if(s.cacheBytes!=null)assert(s.cacheBytes===r.nearCPU+r.coarseCPU,"PERF10 cache mismatch");
      perf.resourceSamples++;for(const k of resourceKeys)range(k,r[k]);
    }
    if(p.memoryLedger!=null){
      const m=p.memoryLedger,keys=["allocationTickets","allocationReservedBytes","peakAllocationReservedBytes","trackedGPUResidentBytes","trackedGPUInFlightBytes","trackedGPURetiredBytes","peakTrackedGPURetiredBytes"];
      assert(keys.every(k=>count(m[k]))&&m.allocationTickets<=32&&m.allocationReservedBytes<=m.peakAllocationReservedBytes&&m.peakAllocationReservedBytes<=256*1024*1024&&(m.allocationTickets===0)===(m.allocationReservedBytes===0)&&m.trackedGPURetiredBytes<=m.trackedGPUInFlightBytes&&m.trackedGPURetiredBytes<=m.peakTrackedGPURetiredBytes,"invalid PERF10 memory ledger");
      for(const k of keys)range(k,m[k]);
    }
    if(p.tuning!=null){
      const v=p.tuning;
      assert(["auto","balanced","performance","endurance","custom"].includes(v.profile)&&["adaptive","startup","waitingSimulation","interior","thermal","memory","lowPower","profile","profileChange"].includes(v.reason)&&[30,60].includes(v.requestedFPS)&&p.targetFPS<=v.requestedFPS&&count(v.admissions)&&v.admissions>=2&&v.admissions<=6&&[70,85,100].includes(v.renderScale)&&[1024,2048].includes(v.shadowSize)&&count(v.deferredFrames)&&count(v.retrySkippedTicks),"invalid PERF10 tuning");
      perf.tuning.samples++;perf.tuning.profiles[v.profile]=(perf.tuning.profiles[v.profile]??0)+1;perf.tuning.reasons[v.reason]=(perf.tuning.reasons[v.reason]??0)+1;
      perf.tuning.deferredFramesMax=Math.max(perf.tuning.deferredFramesMax??0,v.deferredFrames);perf.tuning.retrySkippedTicksMax=Math.max(perf.tuning.retrySkippedTicksMax??0,v.retrySkippedTicks);
    }
    perf.samples++;for(const k of ["leasedBytes","ioBytes","unfinishedIO"])range(k,p[k]);
    perf.denials.allocationMax=Math.max(perf.denials.allocationMax??0,p.allocationDenied);
    perf.denials.ioMax=Math.max(perf.denials.ioMax??0,p.ioDenied);
    if(p.batteryLevel!=null)perf.battery.knownSamples++;
    const q=prior?.perf10;
    if(s.continuous&&q){
      if(p.lowPowerMode&&q.lowPowerMode)perf.lowPowerSeconds+=s.duration;
      if(p.targetFPS===q.targetFPS)perf.targetSeconds[p.targetFPS]=(perf.targetSeconds[p.targetFPS]??0)+s.duration;
      if(p.batteryState===1&&q.batteryState===1&&p.batteryLevel!=null&&q.batteryLevel!=null){
        perf.battery.unpluggedSeconds+=s.duration;
        perf.battery.netUnpluggedPercentagePoints+=(q.batteryLevel-p.batteryLevel)*100;
      }else perf.battery.chargingOrUnknownIntervals++;
    }
  }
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
    if(s.continuous&&prior?.thermal===s.thermal)perf.thermalSeconds[s.thermal]=(perf.thermalSeconds[s.thermal]??0)+s.duration;
    if(s.perf10!=null)optionalPerf(s,s.perf10);
    if(s.presentation!=null){
      const w=s.presentation;
      assert(["intervalCount","longFrames","estimatedMissedSlots"].every(k=>count(w[k]))&&w.longFrames<=w.intervalCount&&finite(w.totalIntervalMS),"invalid presentation window");
      assert(w.intervalCount?finite(w.maxIntervalMS)&&w.maxIntervalMS>0&&w.totalIntervalMS>=w.maxIntervalMS:w.maxIntervalMS==null&&w.totalIntervalMS===0&&w.estimatedMissedSlots===0,"invalid presentation window maximum");
      windowIntervals+=w.intervalCount;windowLong+=w.longFrames;windowMissed+=w.estimatedMissedSlots;
      presentationTimeline.push({elapsed:s.elapsed,epoch:s.epoch,active:s.active,continuous:s.continuous,mode:s.mode,thermal:s.thermal,targetFPS:s.perf10?.targetFPS??null,footprint:s.footprint??null,headroom:s.headroom??null,metalAllocated:s.metalAllocated??null,intervalCount:w.intervalCount,longFrames:w.longFrames,estimatedMissedSlots:w.estimatedMissedSlots,maxIntervalMS:w.maxIntervalMS??null,meanIntervalMS:w.intervalCount?w.totalIntervalMS/w.intervalCount:null});
    }
    prior=s;
  }
  let presentation=null;
  const acceptance={provisionalOnly:true,physicalDeviceCertified:false,releaseAllowed:false,cadence:{},footprint:{status:"insufficient"},headroom:{status:"insufficient"},unresolved:["exact-SHA native iOS build and simulator matrix","independent A15 identity and 10/30/60 minute matched sessions","post-warmup flicker/blank-frame review and lifecycle drain","OOM/jetsam evidence and matched unplugged endurance comparison"]};
  if(t.presentation!=null){
    const p=t.presentation;
    assert(["registered","observed","rejected","longFrames","estimatedMissedSlots"].every(k=>count(p[k]))&&p.observed+p.rejected<=p.registered,"invalid presentation counters");
    const intervals=hist(p.intervals);
    assert(intervals.count<=Math.max(0,p.observed-1)&&p.longFrames<=intervals.count,"invalid presentation interval count");
    assert(intervals.count?finite(p.maxIntervalMS)&&p.maxIntervalMS>0:p.maxIntervalMS==null,"invalid presentation maximum");
    assert(p.longFrames===p.intervals.bins.slice(201).reduce((a,b)=>a+b,0),"invalid long-frame count");
    assert(windowIntervals<=intervals.count&&windowLong<=p.longFrames&&windowMissed<=p.estimatedMissedSlots,"presentation window exceeds total");
    let byTargetFPS=null;
    if(p.byTargetFPS!=null){
      assert(typeof p.byTargetFPS==="object"&&!Array.isArray(p.byTargetFPS)&&Object.keys(p.byTargetFPS).every(k=>["30","60"].includes(k)),"invalid cadence histogram keys");
      byTargetFPS={};const totalBins=Array(501).fill(0);
      for(const [target,h] of Object.entries(p.byTargetFPS)){
        byTargetFPS[target]=hist(h);
        for(let i=0;i<501;i++)totalBins[i]+=h.bins[i];
      }
      assert(totalBins.every((n,i)=>n<=p.intervals.bins[i]),"cadence histogram exceeds global bins");
    }
    presentation={registered:p.registered,observed:p.observed,rejected:p.rejected,callbackCoverage:p.registered?p.observed/p.registered:null,unobserved:p.registered-p.observed-p.rejected,intervals,byTargetFPS,longFrames:p.longFrames,estimatedMissedSlots:p.estimatedMissedSlots,maxIntervalMS:p.maxIntervalMS??null};
  }
  // Screening only, includes warmup and mixed thermal conditions.
  for(const [target,p95Limit,p99Limit] of [[30,40,66.7],[60,20,33.4]]){
    const h=presentation?.byTargetFPS?.[target],coverage=presentation?.callbackCoverage;
    const sufficient=h&&h.count>=300&&coverage!=null&&coverage>=.9;
    acceptance.cadence[target]={status:!sufficient?"insufficient":h.p95.ms<=p95Limit&&h.p99.ms<=p99Limit?"meets-screen":"misses-screen",samples:h?.count??0,p95MS:h?.p95?.ms??null,p99MS:h?.p99?.ms??null,p95Limit,p99Limit,minSamples:300,minCallbackCoverage:.9};
  }
  if(memory.footprint)acceptance.footprint={status:memory.footprint.maxBytes<=1024**3?"meets-screen":"misses-screen",peakBytes:memory.footprint.maxBytes,objectiveBytes:1024**3,samples:memory.footprint.samples};
  if(memory.headroom)acceptance.headroom={status:memory.headroom.minBytes>=384*1024**2?"meets-screen":"misses-screen",minBytes:memory.headroom.minBytes,objectiveBytes:384*1024**2,samples:memory.headroom.samples};
  const cpu=hist(t.cpu),gpu=hist(t.gpu);assert(cpu.count>=cpuCount&&gpu.count>=gpuCount&&gpu.count<=cpu.count,"histogram count mismatch");
  const modePerformance=Object.fromEntries(modes.map(m=>[m,{seconds:modeSeconds[m],frames:modeFrames[m],weightedFPS:modeSeconds[m]>0?modeFrames[m]/modeSeconds[m]:null}]));
  const evidenceCoverage={activeSeconds:seconds,continuousIntervals,slowIntervalsBelow29FPS:slowIntervals,validGPUTimingFraction:cpu.count?gpu.count/cpu.count:null};
  return {schema:1,runtimeHealth:liveness,retainedArchive:archive,acceptance,modePerformance,evidenceCoverage,perf10:perf.samples?perf:null,presentation,presentationTimeline,sourceSha:expectedSha,device:{model:data.device.model,systemVersion:data.device.systemVersion,physicalMemory:data.device.physicalMemory},runtime:data.candidateRuntime?"candidate":"legacy",sampleCount:t.samples.length,recording:t.recording,capacityReached:t.capacityReached,elapsedSeconds:prior?.elapsed??0,continuousSeconds:seconds,unmeasuredSeconds:unmeasured,inactiveEndpointSeconds:paused,epochChanges,completedFrames:frames,weightedFPS:seconds?frames/seconds:null,intervalFPS:{p05:percent(fps,.05),p50:percent(fps,.5),p95:percent(fps,.95)},cpu,gpu,simulation:{sampledSeconds:tickSeconds,ticks,observedTicksPerSecond:tickSeconds?ticks/tickSeconds:null},modeSeconds,observedTravelMeters:distances,memory,thermalSampleCounts:thermal,pressureSampleCounts:pressure,audio,manualReviewRequired:true,physicalDeviceCertified:false,releaseAllowed:false,limitations:["Trace is self-reported; device identity/signing and audio perception need independent verification.","FPS uses valid continuous intervals only; per-mode rates use matching endpoint modes, not exact transition timing. Below-29FPS intervals are diagnostic, not an automatic fail. GPU timing coverage uses valid histogram counts.","Histograms include partial intervals, upper 0.5ms buckets, 250ms overflow. Memory values overlap and must not be summed.","No automatic PASS for travel, fault recovery, full architecture matrix, AirPods or release.","PERF10 battery delta is a signed percentage-point proxy across continuous unplugged endpoints, not joules or watts. Thermal/target duration counts matching endpoints only; transitions and missing data remain unclassified. Presentation slots are estimates, not OS-confirmed dropped frames."]};
}
function selfTest(analyze){
  const sha="a".repeat(40),bins=Array(501).fill(0);bins[10]=30;
  const sample={elapsed:0,duration:0,epoch:1,active:true,continuous:false,phase:"running",mode:"walk",completed:0,submitted:0,backpressure:0,tick:0,cpuCount:0,gpuCount:0,thermal:0,travelMeters:{}};
  const fixture={schema:1,device:{commit:sha,version:"0.14.0",bundleID:"com.zeostudio.VeilLinkNYC.nativeRC",model:"fixture",systemVersion:"fixture"},candidateRuntime:true,deviceTrace:{schema:1,recording:false,capacityReached:false,cpu:{bins,count:30},gpu:{bins,count:30},samples:[sample,{...sample,elapsed:1,duration:1,continuous:true,completed:30,submitted:30,completedFPS:30,tick:60,cpuCount:30,gpuCount:30,footprint:123,travelMeters:{walk:3}},{...sample,elapsed:9,duration:8,epoch:2,active:false,completed:30,submitted:30,tick:60,travelMeters:{walk:3}}]}};
  const a=analyze(fixture,sha);if(a.weightedFPS!==30||a.continuousSeconds!==1||a.unmeasuredSeconds!==8||a.cpu.p99.ms!==5||a.simulation.observedTicksPerSecond!==60||a.releaseAllowed!==false||a.memory.footprint.maxBytes!==123||a.modePerformance.walk.weightedFPS!==30||a.modePerformance.sedan.weightedFPS!==null||a.evidenceCoverage.validGPUTimingFraction!==1||a.evidenceCoverage.continuousIntervals!==1)throw Error("fixture mismatch");
  for(const mutate of [x=>x.device.commit="b".repeat(40),x=>x.deviceTrace.samples[1].completedFPS=60,x=>x.deviceTrace.samples[2].continuous=true,x=>x.deviceTrace.cpu.count=31]){
    const bad=JSON.parse(JSON.stringify(fixture));mutate(bad);let rejected=false;try{analyze(bad,sha)}catch{rejected=true}if(!rejected)throw Error("invalid trace accepted");
  }
  const modern=JSON.parse(JSON.stringify(fixture));
  const p={targetFPS:30,lowPowerMode:true,batteryLevel:.8,batteryState:1,leasedBytes:100,ioBytes:50,unfinishedIO:1,allocationDenied:2,ioDenied:3};
  modern.deviceTrace.samples[0].perf10=p;
  modern.deviceTrace.samples[1].perf10={...p,batteryLevel:.79,resourceAgeSeconds:.2,resource:{epoch:1,timestamp:10,nearCPU:10,coarseCPU:20,nearGPU:30,coarseGPU:40,hdr:50,shadow:60,metalAllocated:70,headroom:80,nearBudget:90,pendingIO:1}};
  const presentBins=Array(501).fill(0);presentBins[34]=1;presentBins[240]=1;
  modern.deviceTrace.presentation={registered:4,observed:3,rejected:0,longFrames:1,estimatedMissedSlots:6,intervals:{bins:presentBins,count:2},maxIntervalMS:120};
  modern.deviceTrace.samples[1].presentation={intervalCount:2,longFrames:1,estimatedMissedSlots:6,maxIntervalMS:120,totalIntervalMS:137};
  modern.deviceTrace.samples[1].perf10.memoryLedger={allocationTickets:1,allocationReservedBytes:4096,peakAllocationReservedBytes:8192,trackedGPUResidentBytes:100,trackedGPUInFlightBytes:150,trackedGPURetiredBytes:50,peakTrackedGPURetiredBytes:60};
  modern.deviceTrace.samples[1].perf10.tuning={profile:"custom",reason:"lowPower",requestedFPS:60,admissions:2,renderScale:85,shadowSize:1024,deferredFrames:3,retrySkippedTicks:8};
  modern.deviceTrace.presentation.byTargetFPS={"30":{bins:presentBins,count:2}};
  const m=analyze(modern,sha);
  if(m.presentation.byTargetFPS["30"].count!==2||m.acceptance.cadence[30].status!=="insufficient"||m.acceptance.releaseAllowed!==false||m.acceptance.footprint.status!=="meets-screen"||m.acceptance.headroom.status!=="insufficient")throw Error("acceptance insufficient evidence mismatch");
  const screened=JSON.parse(JSON.stringify(modern)),screenBins=Array(501).fill(0);screenBins[67]=300;
  screened.deviceTrace.presentation={registered:301,observed:301,rejected:0,longFrames:0,estimatedMissedSlots:0,intervals:{bins:screenBins,count:300},byTargetFPS:{"30":{bins:screenBins,count:300}},maxIntervalMS:33.5};
  delete screened.deviceTrace.samples[1].presentation;
  const screen=analyze(screened,sha);
  if(screen.acceptance.cadence[30].status!=="meets-screen"||screen.acceptance.cadence[60].status!=="insufficient"||screen.releaseAllowed!==false)throw Error("acceptance screen mismatch");
  screenBins[67]=0;screenBins[150]=300;screened.deviceTrace.presentation.maxIntervalMS=75;
  if(analyze(screened,sha).acceptance.cadence[30].status!=="misses-screen")throw Error("acceptance missed screen mismatch");
  if(m.perf10.tuning.samples!==1||m.perf10.tuning.reasons.lowPower!==1||m.perf10.tuning.retrySkippedTicksMax!==8)throw Error("tuning evidence mismatch");
  if(m.perf10.resource.trackedGPURetiredBytes.max!==50||m.perf10.resource.allocationReservedBytes.samples!==1)throw Error("memory ledger fixture mismatch");
  if(m.presentationTimeline.length!==1||m.presentationTimeline[0].meanIntervalMS!==68.5||m.presentationTimeline[0].targetFPS!==30)throw Error("presentation timeline mismatch");
  if(m.perf10.samples!==2||m.perf10.resourceSamples!==1||m.perf10.lowPowerSeconds!==1||m.perf10.targetSeconds[30]!==1||Math.abs(m.perf10.battery.netUnpluggedPercentagePoints-1)>1e-9||m.perf10.battery.unpluggedSeconds!==1||m.perf10.resource.nearCPU.max!==10||m.presentation.callbackCoverage!==.75||m.presentation.longFrames!==1||m.presentation.intervals.p99.ms!==120||m.presentation.unobserved!==1)throw Error("PERF10 fixture mismatch");
  if(a.perf10!==null||a.presentation!==null)throw Error("legacy optional telemetry not preserved");
  for(const mutate of [x=>x.deviceTrace.samples[0].perf10.batteryLevel=2,x=>x.deviceTrace.samples[1].perf10.resource.epoch=99,x=>x.deviceTrace.presentation.longFrames=0,x=>x.deviceTrace.presentation.observed=5,x=>x.deviceTrace.samples[1].perf10.resourceAgeSeconds=3,x=>x.deviceTrace.samples[1].presentation.intervalCount=3,x=>x.deviceTrace.samples[1].perf10.memoryLedger.trackedGPURetiredBytes=151,x=>x.deviceTrace.samples[1].perf10.memoryLedger.allocationTickets=0,x=>x.deviceTrace.samples[1].perf10.tuning.renderScale=1,x=>x.deviceTrace.presentation.byTargetFPS["60"]={bins:presentBins,count:2}]){
    const bad=JSON.parse(JSON.stringify(modern));mutate(bad);let rejected=false;try{analyze(bad,sha)}catch{rejected=true}if(!rejected)throw Error("invalid PERF10 accepted");
  }
  const liveness=JSON.parse(JSON.stringify(fixture));
  liveness.diagnostics={epoch:2,critical:[
    {kind:"presentationGap",elapsedMS:15000,sequence:30,epoch:1,detail:"old epoch"},
    {kind:"presentationGap",elapsedMS:35000,sequence:35,epoch:2,detail:"no valid presentation callback"}
  ],firstFault:{kind:"phase",elapsedMS:20000,sequence:31,epoch:1,detail:"failed GPU receipt=5 no completion for 15 active seconds"},presentationHealth:{
    epoch:2,revision:610,registered:302,successfulGPU:301,observed:10,rejected:2,evicted:228,cancelled:0,episodes:1,recoveries:0,completedSincePresentation:291,pending:64,gapActive:true,lastPresentedFrame:10,lastPresentationUptime:10,lastGPUCompletionUptime:35
  }};
  const h=analyze(liveness,sha).runtimeHealth;
  if(h.firstFault.domain!=="gpu-completion"||h.presentationHealth.events.length!==1||!h.presentationHealth.gapActive||h.displayState!=="unknown"||h.physicalDeviceCertified!==false||h.presentationHealth.callbackCoverage!==10/302)throw Error("runtime health mismatch");
  const passFrame=JSON.parse(JSON.stringify(liveness));
  passFrame.diagnostics.normal=[
    {epoch:2,kind:"v15RenderMesh",detail:"receipt=9 meshDraws=12 meshPipelineChanges=3 meshFrustumCulled=2 meshFrustumTriangles=28"},
    {epoch:2,kind:"v15RenderPass",detail:"receipt=10 gpuCommandMS=unavailable shadowCPUms=0.4 sceneCPUms=2.5 compositeCPUms=0.2 actorRejected=none visualFault=false massingContinuity=false"},
    {epoch:2,kind:"v15RenderCulling",detail:"receipt=10 meshCullEnabled=true shadowConsidered=6 shadowCulled=2 shadowDraws=4 shadowTriangles=48 shadowMass=2"},
    {epoch:2,kind:"v15RenderMesh",detail:"receipt=10 meshDraws=12 meshPipelineChanges=3 meshFrustumCulled=2 meshFrustumTriangles=28"},
  ];
  const rendering=analyze(passFrame,sha).runtimeHealth.rendering;
  if(rendering.samples.length!==1||rendering.incompleteSamples!==1||rendering.samples[0].receipt!==10
    ||rendering.samples[0].gpuCommandMS!==null||rendering.samples[0].sceneCPUms!==2.5
    ||rendering.samples[0].meshFrustumTriangles!==28||rendering.gpuPassTimestampsAvailable)throw Error("render pass fixture mismatch");
  const keptCulling=passFrame.diagnostics.normal[2];
  passFrame.diagnostics.normal[2]={...keptCulling,detail:keptCulling.detail.replace("shadowDraws=4","shadowDraws=3")};
  let invalidPassRejected=false;
  try{analyze(passFrame,sha)}catch{invalidPassRejected=true}
  if(!invalidPassRejected)throw Error("inconsistent render counts accepted");
  const faultDomains=[
    ["failed render starvation kind=noDraw no successful GPU command for 15 active seconds","draw-callback"],
    ["failed render starvation kind=noSubmission no successful GPU command for 15 active seconds","render-submission"],
    ["failed SimulationHost no published progress for 15 active seconds","simulation-snapshot"],
    ["failed monitored streaming IO no completion within 45 active seconds","streaming-io"],
    ["failed resume: no qualifying current-epoch GPU proof within 30 active seconds","resume-proof"],
    ["failed startup deadline; no qualifying frame","startup-deadline"]
  ];
  for(const [detail,domain] of faultDomains){
    const probe=JSON.parse(JSON.stringify(fixture));
    probe.diagnostics={epoch:1,critical:[],firstFault:{kind:"phase",elapsedMS:1000,sequence:1,epoch:1,detail}};
    if(analyze(probe,sha).runtimeHealth.firstFault.domain!==domain)throw Error("fault domain classification mismatch");
  }
  if(analyze(fixture,sha).runtimeHealth!==null)throw Error("legacy diagnostic compatibility");
  const absent=JSON.parse(JSON.stringify(liveness));delete absent.diagnostics.presentationHealth;
  if(analyze(absent,sha).runtimeHealth.presentationHealth!==null)throw Error("unavailable presentation health must remain unknown");
  absent.diagnostics.startupGPUCompletion={epoch:0,receipt:2,elapsedMS:210,scene:"urban"};
  const gpuOnly=analyze(absent,sha).runtimeHealth.startup;
  if(gpuOnly.gpuCompletion.elapsedMS!==210||gpuOnly.drawablePresentation!==null)throw Error("GPU-only startup fixture mismatch");
  absent.diagnostics.startupPresentation={epoch:1,receipt:4,elapsedMS:245.5,scene:"urban"};
  const startup=analyze(absent,sha).runtimeHealth.startup;
  if(startup.drawablePresentation.receipt!==4||startup.drawablePresentation.elapsedMS!==245.5)throw Error("startup presentation fixture mismatch");
  absent.diagnostics.startupPresentation.epoch=3;
  let invalidStartupRejected=false;
  try{analyze(absent,sha)}catch{invalidStartupRejected=true}
  if(!invalidStartupRejected)throw Error("future startup epoch accepted");
  const restored=JSON.parse(JSON.stringify(liveness));restored.diagnostics.presentationHealth.recoveries=1;restored.diagnostics.presentationHealth.gapActive=false;
  restored.diagnostics.critical.push({kind:"presentationRecovered",elapsedMS:36000,sequence:36,epoch:2,detail:"callback observed"});
  if(analyze(restored,sha).runtimeHealth.presentationHealth.gapActive)throw Error("recovery fixture mismatch");
  for(const mutate of [
    x=>x.diagnostics.presentationHealth.epoch=3,
    x=>x.diagnostics.presentationHealth.successfulGPU=303,
    x=>x.diagnostics.presentationHealth.pending=65,
    x=>x.diagnostics.presentationHealth.recoveries=1,
    x=>x.diagnostics.presentationHealth.lastPresentationUptime=null,
    x=>x.diagnostics.presentationHealth.completedSincePresentation=302,
    x=>x.diagnostics.critical[1].sequence=29,
    x=>x.diagnostics.critical[1].epoch=3,
    x=>x.diagnostics.presentationHealth.episodes=0
  ]){
    const bad=JSON.parse(JSON.stringify(liveness));mutate(bad);let rejected=false;
    try{analyze(bad,sha)}catch{rejected=true}if(!rejected)throw Error("invalid runtime health accepted");
  }
  const archived=JSON.parse(JSON.stringify(liveness));
  const sid="12345678-1234-4234-8234-123456789abc",other="87654321-4321-4321-8321-cba987654321";
  const snapshot={...archived.diagnostics,session:sid,droppedNormal:9,droppedCritical:3,staleCallbacks:2,
    normal:[{kind:"metric",detail:"prior metric",sequence:32,epoch:1,elapsedMS:21000}]};
  const copy={session:sid,epoch:2,kind:"segment",sequence:35,payloadBytes:512,snapshot};
  archived.diagnosticsArchive={schema:1,scope:"retained archive copies; not complete session history",
    payloadBudget:8388608,fileBudget:25,recognizedFiles:4,inspectedFiles:4,omittedByFileLimit:0,omittedByByteLimit:1,
    payloadBytes:1024,copies:[copy,{...copy,kind:"latest"}],
    issues:[{session:other,epoch:1,kind:"segment",reason:"payload budget"},{session:other,kind:"latest",reason:"invalid, unreadable or mismatched archive copy"}],complete:false};
  const history=analyze(archived,sha).retainedArchive;
  if(history.validCopies!==2||history.invalidOrOmittedCopies!==2||history.completeRetainedInventory||history.sessions.length!==1||
    history.sessions[0].distinctSequencedEvents!==4||history.sessions[0].internalUncoveredSequences!==2||
    history.sessions[0].presentationByEpoch.length!==1||history.sessions[0].maxDroppedNormal!==9||
    history.sessions[0].firstFault.domain!=="gpu-completion"||history.lifetimeCoverageCertified||history.physicalDeviceCertified)throw Error("archive union mismatch");
  if(analyze(fixture,sha).retainedArchive!==null)throw Error("legacy archive compatibility");
  const rolled=JSON.parse(JSON.stringify(archived));
  rolled.diagnosticsArchive.copies[1].snapshot.critical=[];
  rolled.diagnosticsArchive.copies[1].sequence=32;
  const rolledResult=analyze(rolled,sha).retainedArchive.sessions[0];
  if(rolledResult.distinctSequencedEvents!==4||rolledResult.retainedPresentationEvents.length!==2||rolledResult.presentationByEpoch.length!==1)throw Error("archive ring rollover mismatch");
  const divided=JSON.parse(JSON.stringify(archived));
  const [left,right]=divided.diagnosticsArchive.copies;
  const previousBuild="2".repeat(40);
  left.snapshot.sourceCommit=previousBuild;
  left.snapshot.normal.push({...passFrame.diagnostics.normal[1],sequence:33,elapsedMS:22000},
    {...keptCulling,sequence:34,elapsedMS:22000});
  right.snapshot.normal.push({...passFrame.diagnostics.normal[3],sequence:36,elapsedMS:35000});
  right.sequence=36;
  const restoredPass=analyze(divided,sha).retainedArchive.sessions[0];
  if(restoredPass.sourceCommit!==previousBuild||restoredPass.sourceBoundCopies!==1||
    restoredPass.renderingByEpoch[0].samples[0].receipt!==10||
    restoredPass.renderingByEpoch[0].incompleteSamples!==0)throw Error("archive attribution or split pass mismatch");
  right.snapshot.sourceCommit=sha;
  let mixedSourceRejected=false;
  try{analyze(divided,sha)}catch{mixedSourceRejected=true}
  if(!mixedSourceRejected)throw Error("conflicting archived build accepted");

  const crcArchive=JSON.parse(JSON.stringify(archived));
  Object.assign(crcArchive.diagnosticsArchive.copies[0],{sourceCRC32:"cbf43926",sourceBytes:512,
    sequenceCoverage:{first:30,last:35,uniqueNumbered:4,unnumbered:0,duplicateOccurrences:0,interiorMissing:2}});
  if(!analyze(crcArchive,sha).retainedArchive.sourceChecksumStatus.includes("reported only"))throw Error("archive checksum provenance mismatch");
  for(const mutate of [x=>x.sourceCRC32="wrong",x=>x.sourceBytes=0,x=>x.sequenceCoverage.interiorMissing=0,x=>x.sequenceCoverage.uniqueNumbered=5,x=>delete x.sequenceCoverage]){
    const bad=JSON.parse(JSON.stringify(crcArchive));mutate(bad.diagnosticsArchive.copies[0]);let rejected=false;
    try{analyze(bad,sha)}catch{rejected=true}if(!rejected)throw Error("malformed archive checksum or coverage accepted");
  }
  const completeArchive=JSON.parse(JSON.stringify(archived));
  Object.assign(completeArchive.diagnosticsArchive,{recognizedFiles:2,inspectedFiles:2,omittedByByteLimit:0,issues:[],complete:true});
  if(!analyze(completeArchive,sha).retainedArchive.completeRetainedInventory)throw Error("complete retained inventory not recognized");
  for(const mutate of [
    x=>x.complete=true,x=>x.payloadBytes++,x=>x.recognizedFiles++,x=>x.omittedByByteLimit=0,
    x=>x.copies[0].sequence=36,x=>x.copies[0].snapshot.session=other,x=>x.copies[0].epoch=3,
    x=>x.copies[1].kind="segment",x=>x.copies[1].snapshot.normal[0].detail="conflicting event",
    x=>x.copies[0].snapshot.normal[0].epoch=3,x=>x.copies[0].snapshot.droppedCritical=-1,
    x=>x.copies[0].snapshot.critical.reverse(),x=>x.issues[0].reason="unknown",
    x=>x.copies[0].snapshot.firstFault.sequence=39,x=>x.copies[0].payloadBytes=2097153
  ]){
    const bad=JSON.parse(JSON.stringify(archived));mutate(bad.diagnosticsArchive);let rejected=false;
    try{analyze(bad,sha)}catch{rejected=true}if(!rejected)throw Error("malformed archive accepted");
  }
  return "Device QA analyzer self-test PASS: legacy and PERF10, weighted FPS, gaps, tick rate, histograms, resource, battery, presentation coverage, runtime liveness, retained archive deduplication and malformed evidence.";
}
if(process.argv[2]==='--self-test'){console.log(selfTest(analyze));}else{
 const [file,sha]=process.argv.slice(2);if(!file||!sha)throw Error('Usage: node analyze-v12-device.mjs blackbox.json exact-build-sha');if(statSync(file).size>64*1024*1024)throw Error('input exceeds 64 MiB');console.log(JSON.stringify(analyze(JSON.parse(readFileSync(file,'utf8')),sha),null,2));
}
