"""NOAA NYC 2017 DEM candidate acquisition; compile a bounded shared lattice.

Never run in the game. Output is a candidate resource, not approved driveable ground.
Source TIFF ranges are fetched from NOAA; crop hashes, not whole remote object hashes,
are recorded. The shared mosaic is sampled once so adjoining tile edges are identical.
"""
import argparse
import hashlib
import json
import math
import re
import tempfile
import urllib.request
from pathlib import Path
import numpy as np
import rasterio
from affine import Affine
from rasterio.windows import from_bounds, Window
from rasterio.warp import reproject, Resampling, transform_bounds
from compile_v15_elevation import INV, world_to_ll, HEADER, MISSING
from pack_v15_elevation import build

ROOT='https://noaa-nos-coastal-lidar-pds.s3.amazonaws.com/dem/NYC_topobathy_BE_DEM_2017_9307/'
CAT=ROOT+'stac/noaa_item_collection_m9307.json'
METADATA='https://www.fisheries.noaa.gov/inport/item/64732'
MAX_CELLS=1024
MAX_WINDOW_PIXELS=36_000_000

def sha(raw): return hashlib.sha256(raw).hexdigest()
def canonical(obj): return json.dumps(obj,sort_keys=True,separators=(',',':')).encode()
def intersects(a,b): return a[0]<=b[2] and a[2]>=b[0] and a[1]<=b[3] and a[3]>=b[1]

def selected(catalog,bbox):
    found=[]
    for item in catalog['features']:
        if not intersects(item['bbox'],bbox): continue
        asset=item['assets']['data'];url=asset['href']
        if not re.fullmatch(re.escape(ROOT)+r'be_NYC_[0-9]{3}\.tif',url): raise ValueError('unexpected source URL')
        if asset.get('proj:epsg')!=6539 or asset['raster:bands'][0]['unit']!='US survey foot':
            raise ValueError('unexpected source CRS or units')
        found.append((item['id'],url))
    if not 0<len(found)<=12: raise ValueError('source coverage or source count')
    return sorted(set(found))

def build_region(catalog_bytes,out,x0,z0,nx,nz,spacing):
    if spacing not in (1,2,4,8,16) or not(1<=nx and 1<=nz and nx*nz<=MAX_CELLS):
        raise ValueError('region budget')
    if not all(-10000<=v<=10000 for v in [x0,z0,x0+nx-1,z0+nz-1]):raise ValueError('cell extent')
    cols=nx*64//spacing+1;rows=nz*64//spacing+1
    if rows*cols>5_000_000:raise ValueError('sample budget')
    lon,lat=world_to_ll(x0*64-spacing/2,z0*64-spacing/2)
    transform=Affine(INV[0,0]*spacing,INV[0,1]*spacing,lon,INV[1,0]*spacing,INV[1,1]*spacing,lat)
    corners=[world_to_ll(x,z) for x in (x0*64-spacing,(x0+nx)*64+spacing) for z in (z0*64-spacing,(z0+nz)*64+spacing)]
    bbox=(min(p[0] for p in corners),min(p[1] for p in corners),max(p[0] for p in corners),max(p[1] for p in corners))
    sources=selected(json.loads(catalog_bytes),bbox)
    dst=np.full((rows,cols),np.nan,dtype=np.float64)
    receipts=[]
    # NOAA metadata explicitly identifies vertical NAVD88 / US survey feet.
    # Use horizontal CRS for reproject; convert vertical units once afterwards.
    bounds=transform_bounds('EPSG:4326','EPSG:6539',*bbox,densify_pts=21)
    with rasterio.Env(GDAL_DISABLE_READDIR_ON_OPEN='EMPTY_DIR',CPL_VSIL_CURL_ALLOWED_EXTENSIONS='.tif',GDAL_HTTP_TIMEOUT='45',GDAL_HTTP_MAX_RETRY='2'):
        for name,url in sources:
            with rasterio.open(url) as src:
                if src.count!=1 or src.nodata is None or src.crs is None:raise ValueError('invalid DEM header')
                # NOAA original horizontal CRS may be combined with a vertical CRS.
                from pyproj import CRS
                crs=CRS.from_user_input(src.crs)
                horizontal=crs.sub_crs_list[0] if crs.is_compound else crs
                if horizontal.to_epsg()!=6539:raise ValueError('unexpected raster horizontal CRS')
                if crs.is_compound and crs.sub_crs_list[-1].to_epsg()!=6360:raise ValueError('unexpected vertical CRS')
                if src.transform.b!=0 or src.transform.d!=0 or abs(src.transform.a-1)>1e-6 or abs(src.transform.e+1)>1e-6:raise ValueError('unexpected raster sampling')
                w=from_bounds(bounds[0]-8,bounds[1]-8,bounds[2]+8,bounds[3]+8,src.transform)
                c0=max(0,math.floor(w.col_off));r0=max(0,math.floor(w.row_off))
                c1=min(src.width,math.ceil(w.col_off+w.width));r1=min(src.height,math.ceil(w.row_off+w.height))
                if c1<=c0 or r1<=r0:continue
                if (c1-c0)*(r1-r0)>MAX_WINDOW_PIXELS:raise ValueError('source window budget')
                win=Window(c0,r0,c1-c0,r1-r0)
                raw=src.read(1,window=win)
                tr=src.window_transform(win)
                receipt={'id':name,'url':url,'window':[c0,r0,c1-c0,r1-r0],'transform':list(tr)[:6],'dtype':str(raw.dtype),'nodata':float(src.nodata),'windowSamplesSHA256':sha(raw.astype('<f4',copy=False).tobytes())}
                receipts.append(receipt)
                work=np.full_like(dst,np.nan)
                reproject(raw,work,src_transform=tr,src_crs='EPSG:6539',src_nodata=src.nodata,
                          dst_transform=transform,dst_crs='EPSG:4326',dst_nodata=np.nan,resampling=Resampling.bilinear,num_threads=1)
                take=np.isfinite(work)&~np.isfinite(dst);dst[take]=work[take]
    valid=np.isfinite(dst)
    if not valid.any():raise ValueError('no surveyed samples')
    values=dst*(1200/3937)
    if np.any(np.abs(values[valid])>10000):raise ValueError('unexpected elevation range')
    cm=np.full(dst.shape,MISSING,dtype='<i4');cm[valid]=np.rint(values[valid]*100).astype('<i4')
    source=dict(catalog=CAT,catalogSHA256=sha(catalog_bytes),metadata=METADATA,verticalDatum='NAVD88',sourceUnits='us-ft',horizontalEPSG=6539,windows=receipts,worldCells=[x0,z0,nx,nz],spacing=spacing,validNodes=int(valid.sum()),totalNodes=int(valid.size),minimumMeters=float(values[valid].min()),maximumMeters=float(values[valid].max()),mosaicSamplesSHA256=sha(cm.tobytes()),status='candidate-not-approved-for-world-activation')
    provenance=sha(canonical(source))
    out=Path(out);out.parent.mkdir(parents=True,exist_ok=True)
    with tempfile.TemporaryDirectory(dir=out.parent) as tmp:
        paths=[];n=64//spacing+1;stride=n-1
        for j in range(nz):
            for i in range(nx):
                h=cm[j*stride:j*stride+n,i*stride:i*stride+n]
                count=int(np.count_nonzero(h!=MISSING))
                if not count:continue
                x,z=x0+i,z0+j
                raw=HEADER.pack(b'NYCELEV1',x,z,spacing,n)+h.tobytes()
                p=Path(tmp)/f'{x}_{z}.elev';p.write_bytes(raw)
                p.with_suffix('.elev.json').write_text(json.dumps(dict(format='NYCELEV1',verticalDatum='NAVD88',source='NOAA-9307-window-manifest',sourceSHA256=provenance,sourceUnits='us-ft',cell=[x,z],spacingMeters=spacing,validSamples=count,totalSamples=n*n,sha256=sha(raw))))
                paths.append(p)
        index=build(paths,out)
    (out/'source-receipt.json').write_bytes(canonical(source)+b'\n')
    print(json.dumps(dict(tiles=len(index['tiles']),bytes=index['byteCount'],receipt=source),indent=2))

def main():
    p=argparse.ArgumentParser(description=__doc__)
    p.add_argument('output',type=Path);p.add_argument('--cell-x',type=int,default=-8);p.add_argument('--cell-z',type=int,default=-8)
    p.add_argument('--cells-x',type=int,default=16);p.add_argument('--cells-z',type=int,default=16)
    p.add_argument('--spacing',type=int,choices=(1,2,4,8,16),default=1)
    a=p.parse_args()
    with urllib.request.urlopen(CAT,timeout=45) as f: data=f.read(8*1024*1024+1)
    if len(data)>8*1024*1024:raise ValueError('catalog size')
    build_region(data,a.output,a.cell_x,a.cell_z,a.cells_x,a.cells_z,a.spacing)
if __name__=='__main__':main()
