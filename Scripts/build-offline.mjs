/**
 * City bundle: local HTML, shaders, geography and Three.js for WKWebView.
 * No downsampling, simplification or removal of scene systems.
 */
import fs from 'node:fs/promises';
import path from 'node:path';
import crypto from 'node:crypto';
import {build} from 'esbuild';
const root=process.cwd();
const scene=path.join(root,'Engine','Scene');
const dist=path.join(root,'Build','City');
const htmlPath=path.join(scene,'index.html');
await fs.access(htmlPath);
const html=await fs.readFile(htmlPath,'utf8');
const css=await fs.readFile(path.join(scene,'css','style.css'),'utf8');
const mobile=await fs.readFile(path.join(root,'Runtime','mobile.css'),'utf8');
const bootDiagnostics=await fs.readFile(path.join(root,'Runtime','startup-diagnostics.js'),'utf8');
const result=await build({
  entryPoints:[path.join(scene,'js','main.js')],
  bundle:true,platform:'browser',format:'iife',
  // Safari 15 / iOS 15 WKWebView must parse the entire embedded engine.
  target:['es2020','safari15'],
  minify:false,sourcemap:false,metafile:true,write:false,
  outfile:'nyc.js',logLevel:'warning'
});
if(result.outputFiles.length!==1)throw new Error('Unexpected outputs: inspect assets.');
const js=result.outputFiles[0].text;
let standalone=html
 .replace(/<script\b[^>]*type=["']importmap["'][^>]*>[\s\S]*?<\/script>/gi,'')
 .replace(/<link\b[^>]*rel=["'](?:modulepreload|preconnect)["'][^>]*\/?>/gi,'')
 .replace(/<link\b[^>]*href=["']https:\/\/fonts\.(?:googleapis|gstatic)\.com[^>]*\/?>/gi,'')
 .replace(/<link\b[^>]*rel=["']stylesheet["'][^>]*\/?>/gi,'')
 .replace(/<script\b[^>]*type=["']module["'][^>]*src=["'][^"']+["'][^>]*><\/script>/gi,'')
 .replace('</head>','<style>\n'+(css+'\n'+mobile).replaceAll('</style','<\\/style')+
  '\n</style>\n<script>\n'+bootDiagnostics.replaceAll('</script','<\\/script')+'\n</script>\n</head>')
 .replace('</body>','<script>\n'+(js+'\n').replaceAll('</script','<\\/script')+'\n</script>\n<script>\n'+(await fs.readFile(path.join(root,'Runtime','bridge.js'),'utf8')).replaceAll('</script','<\\/script')+'\n</script>\n</body>');
if(standalone===html||!standalone.includes('WebGPU'))throw new Error('Offline bundle transformation failed');
for(const p of [/<script[^>]+src=["']https?:\/\//i,/<link[^>]+href=["']https?:\/\//i,/<script[^>]+type=["']importmap/i,/<script[^>]+src=["']/i])
 if(p.test(standalone))throw new Error('Remote or unbundled runtime asset: '+p);
await fs.mkdir(dist,{recursive:true});
const binary=Buffer.from(standalone);
await fs.writeFile(path.join(dist,'index.html'),binary);
await fs.writeFile(path.join(dist,'manifest.json'),JSON.stringify({
 schema:1,sourceFiles:Object.keys(result.metafile.inputs).length,
 bytes:binary.length,sha256:crypto.createHash('sha256').update(binary).digest('hex'),
 three:'0.187.0',runtimeCDN:false,sceneDetailReduced:false,
 nativeBluetoothImplemented:false,nativeLANImplemented:false
},null,2));
console.log('Offline HTML',binary.length,'bytes',path.join(dist,'index.html'));