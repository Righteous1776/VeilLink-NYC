from build_v15_level_pads import proposal,corners,overlaps
p=dict(id=1,status='rigid-translation-candidate',x=0,z=0,width=4,depth=4,yaw=0,originalBase=0,height=10,terrainLower=9.8,terrainUpper=10.2)
nodes={(x,z):1000+x*5+z*5 for x in range(-2,3) for z in range(-2,3)}
r=proposal(p,nodes)
assert r['status']=='level-pad-candidate' and r['levelY']==10 and r['buildingCenterY']==15
assert len(r['vertices'])==4 and all(v[1]==10 for v in r['vertices'])
assert r['indices']==[0,2,1,0,3,2]
assert proposal(dict(p,terrainUpper=11),nodes)['status']=='terrace-or-basement-review'
assert overlaps(corners(p),corners(dict(p,x=1))) and not overlaps(corners(p),corners(dict(p,x=4)))
del nodes[(0,0)]
assert proposal(p,nodes)['status']=='missing-footprint-review'
print('V15 level game pad, relief review, overlap and missing samples PASS')
