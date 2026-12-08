import {readFile,mkdir,writeFile,rename,mkdtemp,rm} from 'node:fs/promises';
import {resolve,dirname} from 'node:path';
import {createHash} from 'node:crypto';
import {parseAdaptive} from './v15_curve_road_projection.mjs';
import {coarsen,encode,MAX_DELTA,GRADE_LIMIT,GRADE_HEIGHT_LIMIT} from './v15-coarsen-curve.mjs';
const sha=b=>createHash('sha256').update(b).digest('hex');
const args=process.argv.slice(2),gradeSafe=args.includes('--grade-safe');
const [input,out]=args.filter(x=>x!=='--grade-safe').map(p=>resolve(p));
const tolerance=gradeSafe?GRADE_HEIGHT_LIMIT:MAX_DELTA;
const gradeLimit=gradeSafe?GRADE_LIMIT:null;
if(!input||!out||input===out)throw Error('INPUT OUTPUT');
const source=await readFile(resolve(input,'adaptive.json')),i=JSON.parse(source);
if(i.schema!=='nyc-v15-adaptive-smooth.v2'||i.status!=='candidate-not-active'||i.cells.length!==81)throw Error('coarsen source');
const rows=[],metrics={sourceTriangles:0,triangles:0,vertices:0,bytes:0,coarsenedCells:0,reviewCells:0,maximumCertifiedDelta:0,maximumCertifiedGrade:0,certifiedFans:0,retainedFaces:0,rejectedFans:0};
await mkdir(dirname(out),{recursive:true});
const stage=await mkdtemp(resolve(dirname(out),'.curve-coarsen-'));
try{
    for(const r of i.cells){
        if(r.status!=='within-analytic-mesh-bound'||!r.file){
            rows.push({...r,file:null,sha256:null,triangles:null,vertices:null,bytes:0,status:'review',reasons:r.reasons});
            metrics.reviewCells++;continue;
        }
        const raw=await readFile(resolve(input,r.file));
        if(sha(raw)!==r.sha256)throw Error('coarsen source digest');
        const original=parseAdaptive(raw,r);
        const result=coarsen(original.faces,{tolerance,gradeLimit});
        const encoded=encode(result.faces,r.x,r.z);
        await writeFile(resolve(stage,r.file),encoded.raw);
        rows.push({...r,sourceRefinedCellSHA256:r.sha256,sourceRefinedTriangles:r.triangles,triangles:encoded.triangles,vertices:encoded.vertices,
            bytes:encoded.raw.length,sha256:sha(encoded.raw),maximumCertifiedDelta:result.maximumCertifiedDelta,
            combinedCurveBoundMeters:r.maximumAnalyticMeshError+result.maximumCertifiedDelta,
            certifiedFans:result.certifiedFans,maximumCertifiedGrade:result.maximumCertifiedGrade,rejectedFans:result.rejectedFans,leaves:result.leaves});
        metrics.sourceTriangles+=r.triangles;metrics.triangles+=encoded.triangles;metrics.vertices+=encoded.vertices;metrics.bytes+=encoded.raw.length;
        metrics.coarsenedCells++;metrics.certifiedFans+=result.certifiedFans;metrics.retainedFaces+=result.retainedFaces;
        metrics.maximumCertifiedDelta=Math.max(metrics.maximumCertifiedDelta,result.maximumCertifiedDelta);
        metrics.maximumCertifiedGrade=Math.max(metrics.maximumCertifiedGrade,result.maximumCertifiedGrade);
        metrics.rejectedFans+=result.rejectedFans;
    }
    if(metrics.coarsenedCells+metrics.reviewCells!==81||metrics.coarsenedCells===0||metrics.triangles>=metrics.sourceTriangles)throw Error('coarsen result');
    const report={schema:gradeSafe?'nyc-v15-adaptive-smooth.v4':'nyc-v15-adaptive-smooth.v3',status:'candidate-not-active',
        sourcePilotSHA256:i.sourcePilotSHA256,sourceElevationIndexSHA256:i.sourceElevationIndexSHA256,sourceElevationBinarySHA256:i.sourceElevationBinarySHA256,
        sourceRefinedSHA256:sha(source),incrementalErrorLimitMeters:tolerance,incrementalGradientLimit:gradeLimit,maximumLeafMeters:16,...metrics,cells:rows,
        limitations:['coarsened piecewise affine candidate, not continuous physical curve',
            gradeSafe?'additional reference height error up to 5 mm and gradient error up to 0.8 percentage points in any direction':'additional certified reference error up to 1 cm; combined analytic bound up to 3.5 cm',
            'all reference tile boundary positions preserved; reviewed cells not emitted',
            'requires actual road projection and slope validation before use']};
    await writeFile(resolve(stage,'adaptive.json'),JSON.stringify(report));
    await rename(stage,out);
    console.log(JSON.stringify({...report,cells:rows.length,reduction:1-metrics.triangles/metrics.sourceTriangles}));
}catch(e){await rm(stage,{recursive:true,force:true});throw e}
