import test from 'node:test';
import assert from 'node:assert/strict';
import {readFileSync,existsSync} from 'node:fs';
import {offsetAt,profileCorrection,verifyFitPlan,fitStationTables,injectSurveyFit} from '../../Tools/WorldCompiler/bridge-survey-fit.mjs';
import {planAllRepairs,stationTables} from '../../Tools/WorldCompiler/bridge-approach-repair.mjs';

test('conditional fit fades smoothly and preserves protected span',()=>{
  const f={length:300,start:{endpointRise:13,blendMeters:80},end:{endpointRise:7,blendMeters:60}};
  assert.equal(profileCorrection(0,300,f),13);
  assert.equal(profileCorrection(1,300,f),7);
  assert.equal(profileCorrection(.5,300,f),0);
  assert.equal(offsetAt(80,13,80),0);
  assert.ok(offsetAt(79.999,13,80)<1e-7);
});
test('strict source anchor, unchanged non-target constructor, rejects layout drift',()=>{
  const compact={brooklyn:{length:300,start:{endpointRise:13,blendMeters:80},end:{endpointRise:7,blendMeters:60}},
    verrazzano:{length:500,start:{endpointRise:29,blendMeters:80},end:{endpointRise:9,blendMeters:60}}};
  const raw=readFileSync(new URL('../../Engine/Scene/js/boroughs.js',import.meta.url),'utf8');
  const patched=injectSurveyFit(raw,compact);
  assert.ok(patched.includes('if(!fit)return originalProfile;'));
  assert.ok(patched.includes('return t=>originalProfile(t)+profileCorrection'));
  assert.throws(()=>injectSurveyFit(raw.replace('function makeDeckProfile(','function badProfile('),compact));
  assert.throws(()=>injectSurveyFit(raw,{brooklyn:compact.brooklyn}));
});
test('real pinned survey plan agrees with authored stations and preserves fixed centres',()=>{
  const path='Build/R97Fit/fit-plan.json';
  assert.ok(existsSync(path),'actual retained survey plan must be built first');
  const plan=JSON.parse(readFileSync(path,'utf8')),fits=verifyFitPlan(plan);
  const tables=fitStationTables(plan),old=stationTables(planAllRepairs());
  for(const id of ['brooklyn','verrazzano']){
    assert.equal(tables[id].segments,old[id].segments);
    assert.equal(tables[id].points[0][1],fits[id].start.endpointRise);
    assert.ok(Math.abs(tables[id].points.at(-1)[1]-fits[id].end.endpointRise)<1e-7);
    let fixed=0;
    for(let i=0;i<tables[id].points.length;i++){
      const [x,y,z]=tables[id].points[i],q=old[id].points[i];
      assert.equal(x,q[0]);assert.equal(z,q[2]);
      if(profileCorrection(i/tables[id].segments,fits[id].length,fits[id])===0){
        assert.equal(y,q[1]);fixed++;
      }
    }
    assert.ok(fixed>100);
  }
  for(const mutator of [
    p=>p.surveyArtifact=0,p=>p.bridges[0].terminalFits.start.blendMeters=10000,
    p=>p.bridges[0].stationHeights[1][2]+=1,p=>p.bridges[0].changedStations++,
    p=>p.bridges[0].anchorStations[0]+=5]){
    const p=structuredClone(plan);mutator(p);
    assert.throws(()=>verifyFitPlan(p));
  }
});
