import tempfile
from pathlib import Path
import numpy as np
import rasterio
from rasterio.transform import from_origin
from compile_v15_elevation import tile, HEADER

with tempfile.TemporaryDirectory() as tmp:
    p=Path(tmp)/'synthetic.tif'
    with rasterio.open(p,'w',driver='GTiff',width=500,height=500,count=1,dtype='float32',crs='EPSG:4326',transform=from_origin(-74.005,40.775,.0001,.0001),nodata=-9999) as f:
        f.write(np.full((500,500),100,dtype='float32'),1)
    def sample(x,z,units):
        raw,v,t=tile(p,x,z,4,units)
        assert v==t==289
        assert HEADER.unpack_from(raw)==(b'NYCELEV1',x,z,4,17)
        return np.frombuffer(raw[HEADER.size:],dtype='<i4').reshape(17,17)
    a=sample(-1,0,'us-ft');b=sample(0,0,'us-ft')
    assert np.all(a==3048) and np.array_equal(a[:,-1],b[:,0])
    assert np.all(sample(0,-1,'m')==10000)
    try: tile(p,1000,1000,4,'m')
    except ValueError: pass
    else: raise AssertionError('empty coverage accepted')
print('V15 synthetic DEM conversion, units, shared boundaries, missing coverage PASS')
