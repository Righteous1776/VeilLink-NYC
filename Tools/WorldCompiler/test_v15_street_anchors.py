from align_v15_street_anchors import sample,anchors
n={(0,0):100,(1,0):200,(0,1):300,(1,1):600}
assert sample(n,.5,.5)==3.5
assert sample(n,2,2) is None
r,s=anchors([dict(x=.5,z=.5,y=.25),dict(x=.5,z=.5,y=4),dict(x=3,z=3,y=0)],n,'tree')
assert len(r)==1 and r[0]['newY']==3.75 and s=={'candidate':1,'elevated-site-review':1,'outside-or-missing':1}
r,s=anchors([dict(x=.5,z=.5,y=5,spot=True),dict(x=.5,z=.5,y=5,spot=True,store=True)],n,'lamp')
assert len(r)==1 and r[0]['newY']==8.5 and s['attachment-review']==1
print('V15 street anchor exact triangular height and attachment exclusions PASS')
