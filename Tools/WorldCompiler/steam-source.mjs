// Build-only exact source cloud channels. Canvas is only a byte container.
export function bakeSteamCloud(source){
 const a='let _smokeCloudTexture = null;',b='/**\n * ConEd Iconic Street Steam Stack Volumetric Billowing';
 if(source.split(a).length!==2||source.split(b).length!==2)throw Error('steam cloud source anchors');
 const body=source.slice(source.indexOf(a),source.indexOf(b));
 let pixels;
 const document={createElement:()=>({getContext:()=>({
  createImageData:(w,h)=>({data:new Uint8ClampedArray(w*h*4)}),
  putImageData:img=>{pixels=img.data}
 })})};
 const THREE={CanvasTexture:class{},ClampToEdgeWrapping:1};
 new Function('THREE','document',body+';getSmokeCloudTexture();')(THREE,document);
 if(!pixels||pixels.length!==256*256*4)throw Error('steam source dimensions');
 const levels=[pixels];
 for(let w=256;w>1;w>>=1){
  const prev=levels.at(-1),next=new Uint8Array(w*w);
  for(let y=0;y<w/2;y++)for(let x=0;x<w/2;x++)for(let c=0;c<4;c++){
   const i=(y*2*w+x*2)*4+c;
   next[(y*(w/2)+x)*4+c]=Math.round((prev[i]+prev[i+4]+prev[i+w*4]+prev[i+w*4+4])*.25);
  }
  levels.push(next);
 }
 return levels;
}
export function validateSteamParticles(rows){
 if(!Array.isArray(rows)||rows.length!==504)throw Error('original steam particle count');
 for(let i=0;i<rows.length;i++){
  const p=rows[i],j=i%36,stack=Math.floor(i/36);
  if(!Array.isArray(p)||p.length!==12||!p.every(Number.isFinite)||Math.abs(p[0])>100000||Math.abs(p[2])>100000||p[1]!==2.75||p[3]!==0||p[5]<7.39||p[5]>7.41||p[7]!==0||Math.abs(p[4])>1.01||Math.abs(p[6])>.23||Math.abs(p[8]-(j+(stack*.37)%1)/36)>1e-6||Math.abs(p[9]-(j%2===0?1:-1)*(.28+(j*.19+stack*.13)%.45))>1e-6||Math.abs(p[10]-(j*1.73+stack*2.41)%(Math.PI*2))>1e-6||Math.abs(p[11]-(.86+(j*.31+stack*.17)%.36))>1e-6)throw Error('source steam particle '+i);
  const first=rows[stack*36];
  if(p.slice(0,8).some((v,k)=>v!==first[k]))throw Error('source steam stack coherence');
 }
 if(new Set(rows.filter((_,i)=>i%36===0).map(p=>p[0]+','+p[2])).size!==14)throw Error('source steam site uniqueness');
 return rows;
}
