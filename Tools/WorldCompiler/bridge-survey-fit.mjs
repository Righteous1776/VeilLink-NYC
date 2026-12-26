// Build-only conditional vertical fit. The actual bridge constructors,
// deck attributes, railing and lighting helpers remain the R95 originals.
// The source profile supplied by the constructor is amended only before
// each protected anchorage; the original suspension span is unchanged.
import {planAllRepairs,bridgeFrameMeters,sampleProfile,stationTables} from './bridge-approach-repair.mjs';
export const fitSchema='nyc-v15-survey-bridge-fit.v1';
export const fitHypothesis='conditional-source-Y-as-NAVD88-metres-not-certified';
const need=(value,label)=>{if(!value)throw Error('bridge survey fit '+label)};
const equal=(a,b,eps=1e-7)=>Number.isFinite(a)&&Number.isFinite(b)&&Math.abs(a-b)<=eps;
export function offsetAt(s,rise,blend){
  if(s>=blend)return 0;
  const q=Math.max(0,s/blend);
  return rise*(1-q*q*(3-2*q));
}
export function profileCorrection(t,length,ends){
  const s=length*Math.max(0,Math.min(1,t));
  return offsetAt(s,ends.start.endpointRise,ends.start.blendMeters)+
    offsetAt(length-s,ends.end.endpointRise,ends.end.blendMeters);
}
export function verifyFitPlan(plan,sourcePlans=planAllRepairs()){
  need(plan?.schema===fitSchema&&plan.admission==='held-not-shipping'&&
       plan.datumHypothesis===fitHypothesis&&plan.surveyArtifact===17817356966&&
       plan.candidateSourceSHA256==='6a9e051b5653b1514819bdeba3279237bf009f7603625a6f52e866bcabddb86b'&&
       plan.bridgePlanSHA256==='9255888c11da5cfd2324b6310060b8322bf4a67cdda0b2e2a8da4b509812be89'&&
       plan.bridgeEvidenceSHA256==='9f40c85bea237422606133c2cfcd5f6bc6759d4dad0dd9ac71048a430db77a63'&&
       plan.approachGradeLimit===.20&&Array.isArray(plan.bridges)&&plan.bridges.length===2,'plan identity');
  const compact={};
  for(const p of sourcePlans){
    const f=bridgeFrameMeters(p.candidate),base=sampleProfile(p);
    const rows=plan.bridges.filter(b=>b.id===p.id);
    need(rows.length===1,'target identity');
    const b=rows[0],ends=b.terminalFits;
    need(b.segments===base.segments&&equal(b.length,f.L)&&b.width===p.candidate.width&&
         b.deckY===p.candidate.deckY&&b.anchorBodyLength===p.candidate.anchorage[0]&&
         equal(b.stationStep,f.L/base.segments)&&Array.isArray(b.stationHeights)&&
         b.stationHeights.length===base.points.length&&equal(b.anchorStations[0],f.anchors[0])&&
         equal(b.anchorStations[1],f.anchors[1])&&b.towerStations.every((v,i)=>equal(v,f.towerMeters[i])),
         'source extent');
    for(const side of ['start','end']){
      const e=ends[side],a=side==='start'?f.anchors[0]:f.L-f.anchors[1];
      need(e.landing===p.id+'-'+side&&Number.isFinite(e.endpointRise)&&Math.abs(e.endpointRise)<100&&
        equal(e.approachMeters,a)&&e.blendMeters>=20&&e.blendMeters<=a-b.anchorBodyLength/2-12+1e-7&&
        equal(e.blendMeters/b.stationStep,Math.round(e.blendMeters/b.stationStep))&&
        e.grade.minimum>=-1e-7&&e.grade.absoluteMaximum<=.200001&&
        e.sourceMosaicSHA256===plan.surveyPins[e.landing].mosaicSHA256,'protected approach fit');
    }
    let maxGrade=0,last=null,changed=0;
    for(let i=0;i<base.points.length;i++){
      const orig=base.points[i],r=b.stationHeights[i];
      need(Array.isArray(r)&&r.length===3&&equal(r[0],orig.s)&&equal(r[1],orig.y),'exact source station');
      const y=orig.y+profileCorrection(i/base.segments,f.L,ends);
      need(equal(r[2],y),'fitted station disagreement');
      if(!equal(y,orig.y))changed++;
      if(last!==null)maxGrade=Math.max(maxGrade,Math.abs(y-last)/b.stationStep);
      last=y;
    }
    need(changed===b.changedStations&&b.unchangedStations===base.points.length-changed&&
         equal(maxGrade,b.sampledMaxGrade)&&maxGrade<=.200001&&b.analyticMaxGrade<=.200001&&
         [f.anchors[0],f.anchors[1],...f.towerMeters].every(s=>profileCorrection(s/f.L,f.L,ends)===0),
         'source grade or protected span');
    compact[p.id]={length:f.L,start:{endpointRise:ends.start.endpointRise,blendMeters:ends.start.blendMeters},
      end:{endpointRise:ends.end.endpointRise,blendMeters:ends.end.blendMeters}};
  }
  return compact;
}
export function fitStationTables(plan,sourcePlans=planAllRepairs()){
  const c=verifyFitPlan(plan,sourcePlans),base=stationTables(sourcePlans);
  for(const [id,table] of Object.entries(base)){
    const e=c[id];
    table.points=table.points.map(([x,y,z],i)=>[x,y+profileCorrection(i/table.segments,e.length,e),z]);
  }
  return base;
}
// Each target constructor uses the original authored makeDeckProfile through
// a strict substitution; no arbitrary replacement of a material or mesh.
export function injectSurveyFit(source,compact){
  need(compact&&Object.keys(compact).sort().join(',')==='brooklyn,verrazzano','compact identity');
  const a='function makeDeckProfile(spec, r1, r2, rampFrac) {';
  const b='  return (t) => {';
  need(source.split(a).length===2,'profile anchor');
  const begin=source.indexOf(a),end=source.indexOf('\nfunction createBridgeMaterials()',begin);
  need(end>begin,'profile block boundary');
  let block=source.slice(begin,end);
  need(block.split(b).length===2&&block.endsWith('  };\n}\n'),'profile return anchor');
  block=block.replace(b,'  const originalProfile = (t) => {');
  block=block.slice(0,-'  };\n}\n'.length)+
    '  };\n'+
    '  const bridgeFits='+JSON.stringify(compact)+';\n'+
    '  const fit=bridgeFits[spec.id];\n'+
    '  if(!fit)return originalProfile;\n'+
    '  const offsetAt='+offsetAt.toString()+';\n'+
    '  const profileCorrection='+profileCorrection.toString()+';\n'+
    '  return t=>originalProfile(t)+profileCorrection(t,fit.length,fit);\n'+
    '}\n';
  return source.slice(0,begin)+block+source.slice(end);
}
