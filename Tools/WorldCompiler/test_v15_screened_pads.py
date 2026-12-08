from shapely.geometry import Polygon
from screen_v15_level_pads import tile_mesh,tess
nodes={(x,z):1000+x for x in range(65) for z in range(65)}
g=Polygon([(1.2,1.2),(2.8,1.2),(2.8,2.8),(1.2,2.8)])
m,area,cut=tile_mesh(nodes,0,0,[({'id':1,'levelY':10.02},g)])
assert abs(area-2.56)<1e-8 and cut>0 and len(m)>8192
assert all((b[0]-a[0])*(c[2]-a[2])-(b[2]-a[2])*(c[0]-a[0])<0 for a,b,c in m)
assert abs(sum(abs((b[0]-a[0])*(c[2]-a[2])-(b[2]-a[2])*(c[0]-a[0]))*.5 for a,b,c in m)-4096)<.01
assert any(all(abs(v[1]-10.02)<1e-5 for v in t) for t in m)
print('V15 footprint-local clipping, flat inside, preserved area, upward topology PASS')
