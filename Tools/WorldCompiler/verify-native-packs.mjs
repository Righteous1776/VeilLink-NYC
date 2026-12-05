import {readFile} from 'node:fs/promises';
import {createHash} from 'node:crypto';
import {resolve} from 'node:path';
const dir=resolve(process.argv[2]||'Build/NativeWorld');
const packs=[['lines','nyc-native-lines.v1',64,48],['massing','nyc-native-massing.v2',64,48],['skyline','nyc-native-massing.v2',256,48],['static','nyc-native-static.v1',64,48],['scenery','nyc-native-static.v1',64,48],['street','nyc-native-static.v1',64,48],['boroughs','nyc-native-boroughs.v1',256,64],['terrain','nyc-native-static.v1',256,48]];
for(const [name,schema,cell,record] of packs){
 const stem='world-'+name;
 const index=JSON.parse(await readFile(resolve(dir,stem+'.index.json'),'utf8'));
 const data=await readFile(resolve(dir,stem+'.bin'));
 if(index.schema!==schema||index.cellMeters!==cell||index.recordBytes!==record||index.bytes!==data.length||
    index.fragments*record!==data.length||createHash('sha256').update(data).digest('hex')!==index.binarySHA256)throw Error(stem+' index/binary mismatch');
 if(name==='street'){
  const sites=await readFile(resolve(dir,'world-tree-sites.json'));
  if(createHash('sha256').update(sites).digest('hex')!==index.treeSitesSHA256||JSON.parse(sites).length!==index.treeSites)throw Error('tree sites mismatch');
 }
 let cursor=0;
 for(const c of index.chunks){
  if(c.offset!==cursor||c.bytes!==c.count*record||c.bytes<=0||c.bytes>1048576||c.offset+c.bytes>data.length||
    createHash('sha256').update(data.subarray(c.offset,c.offset+c.bytes)).digest('hex')!==c.sha256)throw Error(stem+' cell mismatch');
  cursor+=c.bytes;
 }
 if(cursor!==data.length)throw Error(stem+' incomplete coverage');
 console.log(stem+' verified: '+data.length+' bytes; '+index.chunks.length+' cells');
}
const index=JSON.parse(await readFile(resolve(dir,'actors.index.json'),'utf8'));
const data=await readFile(resolve(dir,'sedan.bin'));
if(index.schema!=='nyc-native-actors.v2'||index.bytes!==data.length||index.vertices*48!==data.length||
 createHash('sha256').update(data).digest('hex')!==index.sha256)throw Error('actor pack mismatch');
console.log('All native world packages verified');
