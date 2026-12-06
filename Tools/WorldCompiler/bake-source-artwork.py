#!/usr/bin/env python3
"""Bake the original CanvasTexture factories offline; do not redraw artwork."""
import base64, hashlib, json
from pathlib import Path
from playwright.sync_api import sync_playwright

root=Path("Engine/Scene/js")
out=Path("Build/NativeWorld")
out.mkdir(parents=True,exist_ok=True)
tsl=(root/"tsl-materials.js").read_text(encoding="utf-8")
actors=(root/"actor-models.js").read_text(encoding="utf-8")
buildings=(root/"buildings.js").read_text(encoding="utf-8")

def extract(source,start,end):
    assert source.count(start)==1 and source.count(end)==1, (start,end)
    a=source.index(start); b=source.index(end,a+len(start))
    return source[a:b].strip()

billboards=extract(tsl,"function createBillboardCanvasTexture(themeKey) {","function createBillboardMaterial(themeIndex = 0) {")
plates=extract(actors,"function carPlateTexture() {","/**\n * Creates the TSL material for lofted vehicles.")
store_themes=extract(buildings,"  const signThemes = [","  const MAX_SIGNS_PER_THEME")
store_draw=extract(buildings,"    const c = document.createElement('canvas');","    const tex = new THREE.CanvasTexture(c);")
script="""
({billboards,plates,storeThemes,storeDraw})=>{
 const THREE={CanvasTexture:class{constructor(image){this.image=image;}},SRGBColorSpace:'srgb'};
 const makeBillboard=new Function('THREE',billboards+';return createBillboardCanvasTexture;')(THREE);
 const makePlates=new Function('THREE','let _carPlateTexture;'+plates+';return carPlateTexture;')(THREE);
 function levels(source,sx,sy,width,height){
   const c=document.createElement('canvas');c.width=width;c.height=height;
   let ctx=c.getContext('2d');ctx.drawImage(source,sx,sy,width,height,0,0,width,height);
   const list=[];
   while(true){
      const rgba=ctx.getImageData(0,0,c.width,c.height).data;
      let str='';for(let i=0;i<rgba.length;i+=8192)str+=String.fromCharCode(...rgba.subarray(i,i+8192));
      list.push(btoa(str));
      if(c.width===1&&c.height===1)break;
      const d=document.createElement('canvas');d.width=Math.max(1,c.width>>1);d.height=Math.max(1,c.height>>1);
      const next=d.getContext('2d');next.imageSmoothingEnabled=true;next.imageSmoothingQuality='high';
      next.drawImage(c,0,0,d.width,d.height);
      c.width=d.width;c.height=d.height;ctx=c.getContext('2d');ctx.drawImage(d,0,0);
   }
   return list;
 }
 const posters=Array.from({length:6},(_,i)=>{const c=makeBillboard(i).image;if(c.width!==512||c.height!==256)throw Error('poster dimensions');return levels(c,0,0,512,256);});
 const makeStores=new Function(storeThemes+";return signThemes.map(st=>{"+storeDraw+";return c;});");
 const stores=makeStores();if(stores.length!==5||stores.some(c=>c.width!==512||c.height!==96))throw Error("store dimensions");
 const p=makePlates().image;if(p.width!==128||p.height!==256)throw Error('plate dimensions');
 return {billboards:posters,plates:Array.from({length:4},(_,i)=>levels(p,0,i*64,128,64)),stores:stores.map(c=>levels(c,0,0,512,96))};
}
"""
with sync_playwright() as p:
    browser=p.chromium.launch(headless=True)
    try:
        page=browser.new_page()
        page.route("http://**/*",lambda r:r.abort())
        page.route("https://**/*",lambda r:r.abort())
        result=page.evaluate(script,{"billboards":billboards,"plates":plates,"storeThemes":store_themes,"storeDraw":store_draw})
    finally:
        browser.close()
entries={}
for name,w,h,count in [("billboards",512,256,6),("plates",128,64,4),("stores",512,96,5)]:
    slices=result[name]
    assert len(slices)==count
    mip_count=max(w,h).bit_length()
    data=bytearray()
    base_digests=set()
    for levels in slices:
        assert len(levels)==mip_count
        for level,encoded in enumerate(levels):
            raw=base64.b64decode(encoded,validate=True)
            assert len(raw)==max(1,w>>level)*max(1,h>>level)*4
            if level==0:
                assert len(set(raw[0::4]))>8 and len(set(raw[1::4]))>8,"blank source artwork"
                assert all(a==255 for a in raw[3::4]),"unexpected transparent artwork"
                base_digests.add(hashlib.sha256(raw).hexdigest())
            data.extend(raw)
    assert len(base_digests)==count,"duplicate atlas slices"
    filename=name+".rgba"
    (out/filename).write_bytes(data)
    entries[name]={"file":filename,"width":w,"height":h,"slices":count,"mips":mip_count,"bytes":len(data),"sha256":hashlib.sha256(data).hexdigest()}
manifest={"schema":"nyc-source-artwork.v1","entries":entries,"sources":{name:hashlib.sha256((root/name).read_bytes()).hexdigest() for name in ["tsl-materials.js","actor-models.js","buildings.js"]}}
(out/"source-artwork.index.json").write_text(json.dumps(manifest,separators=(",",":"))+"\n",encoding="utf-8")
print(json.dumps(manifest))
