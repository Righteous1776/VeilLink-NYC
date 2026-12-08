import struct,math
from align_v15_massing import candidate,envelope
nodes={(x,z):1000+10*x+20*z for x in range(-10,11) for z in range(-10,11)}
r=struct.pack('<II8fIf',7,1,0,5,0,4,10,4,0,.5,0,1)
c=candidate(r,nodes)
assert c['terrainLower']==9.4 and c['terrainUpper']==10.6
assert abs(c['newY']-15.6)<1e-5 and c['height']==10
assert c['foundationBottom']==9.4 and c['foundationTop']>=10.599
assert envelope(nodes,0,0,4,4,math.pi/4)==(9.1,10.9)
del nodes[(0,0)]
assert candidate(r,nodes)['status']=='boundary-or-coverage-review'
print('V15 massing conservative terrain bounds, height preservation and missing coverage PASS')
