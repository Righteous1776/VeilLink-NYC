"""Compile a single 64 m world-aligned DEM tile; no network or runtime dependency."""
import argparse
import hashlib
import json
import struct
from pathlib import Path
import numpy as np
import rasterio
from affine import Affine
from rasterio.warp import reproject, Resampling

# Exact affine constants from Engine/Scene/js/boroughs.js LL().
M = np.array([[73845.537, -53872.251], [-40967.61, -97106.601]])
INV = np.linalg.inv(M)
ANCHOR = np.array([-73.98185, 40.75318])
OFFSET = np.array([-54.351, 69.424])
MISSING = -2147483648
CELL = 64
HEADER = struct.Struct('<8siiII')

def world_to_ll(x, z):
    return ANCHOR + INV @ (np.array([x, z]) - OFFSET)

def tile(source, cx, cz, spacing, units):
    if spacing not in (1, 2, 4, 8, 16) or units not in ('m', 'us-ft'):
        raise ValueError('invalid sampling or units')
    if not (-10000 <= cx <= 10000 and -10000 <= cz <= 10000):
        raise ValueError('cell outside supported bounds')
    n = CELL // spacing + 1
    # Raster pixel centers equal shared world-lattice sample nodes.
    lon, lat = world_to_ll(cx * CELL - spacing / 2, cz * CELL - spacing / 2)
    transform = Affine(INV[0, 0]*spacing, INV[0, 1]*spacing, lon,
                       INV[1, 0]*spacing, INV[1, 1]*spacing, lat)
    dst = np.full((n, n), np.nan, dtype=np.float64)
    with rasterio.open(source) as src:
        if not src.crs or src.count != 1 or src.nodata is None:
            raise ValueError('require single-band georeferenced DEM with explicit nodata')
        reproject(rasterio.band(src, 1), dst, dst_transform=transform,
                  dst_crs='EPSG:4326', src_nodata=src.nodata, dst_nodata=np.nan,
                  resampling=Resampling.bilinear, num_threads=1)
    values = dst * (1200/3937 if units == 'us-ft' else 1.0)
    valid = np.isfinite(values)
    if not valid.any():
        raise ValueError('tile has no measured coverage')
    if np.any(np.abs(values[valid]) > 10000):
        raise ValueError('elevation outside supported range; verify units')
    cm = np.full((n,n), MISSING, dtype='<i4')
    cm[valid] = np.rint(values[valid]*100).astype('<i4')
    return HEADER.pack(b'NYCELEV1',cx,cz,spacing,n)+cm.tobytes(), int(valid.sum()), n*n

def main():
    p=argparse.ArgumentParser(description=__doc__)
    p.add_argument('source',type=Path);p.add_argument('output',type=Path)
    p.add_argument('--cell-x',type=int,required=True);p.add_argument('--cell-z',type=int,required=True)
    p.add_argument('--spacing',type=int,choices=(1,2,4,8,16),default=4)
    p.add_argument('--units',choices=('m','us-ft'),required=True)
    p.add_argument('--datum',choices=('NAVD88',),required=True)
    p.add_argument('--source-id',required=True);p.add_argument('--source-sha256',required=True)
    a=p.parse_args()
    with a.source.open('rb') as f: digest=hashlib.file_digest(f,'sha256').hexdigest()
    if digest != a.source_sha256.lower(): raise ValueError('source checksum mismatch')
    data, valid, total=tile(a.source,a.cell_x,a.cell_z,a.spacing,a.units)
    a.output.parent.mkdir(parents=True,exist_ok=True)
    a.output.write_bytes(data)
    a.output.with_suffix(a.output.suffix+'.json').write_text(json.dumps(dict(format='NYCELEV1',source=a.source_id,sourceSHA256=digest,verticalDatum=a.datum,sourceUnits=a.units,cell=[a.cell_x,a.cell_z],spacingMeters=a.spacing,validSamples=valid,totalSamples=total,sha256=hashlib.sha256(data).hexdigest()),indent=2)+'\n')

if __name__=='__main__': main()
