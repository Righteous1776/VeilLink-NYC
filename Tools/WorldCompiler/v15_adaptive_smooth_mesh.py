"""Curvature-bounded conforming tessellation of the V15 C1 survey field.

A metre square chooses 1,2,4,8 divisions from a Bernstein Hessian bound.
Each shared edge uses the larger of both adjacent levels. Boundary
sub-quads with finer edges use a centre fan, not a T-junction or skirt.
The 1/64 m XZ lattice makes all split positions exactly representable.
"""
from functools import lru_cache
import numpy as np

LEVELS=(1,2,4,8,16,32)
LATTICE=64
TARGET=.025
CELL_TRIANGLE_LIMIT=131072

def hessian_bound(s):
    """A conservative interpolation error bound B/n² for any triangle
    inside a sub-square of side 1/n.

    Taylor's remainder, averaged with barycentric weights, is bounded
    by (Mxx+2Mxz+Mzz)/(8*n²), since each coordinate variance is at most
    one quarter of the squared coordinate range. Bernstein derivative
    control extrema bound the respective Hessian components everywhere.
    """
    h=s.h
    p=np.empty((*((h.shape[0]-1,h.shape[1]-1)),4,4),dtype=np.float64)
    for z in (0,1):
        for x in (0,1):
            zs=slice(1,None) if z else slice(None,-1)
            xs=slice(1,None) if x else slice(None,-1)
            a,b=z*3,x*3
            sz,sx=1-2*z,1-2*x
            q=h[zs,xs]
            dx=s.dx[zs,xs]*sx/3
            dz=s.dz[zs,xs]*sz/3
            p[:,:,a,b]=q
            p[:,:,a,b+sx]=q+dx
            p[:,:,a+sz,b]=q+dz
            p[:,:,a+sz,b+sx]=q+dx+dz
    xx=6*np.max(np.abs(np.diff(p,n=2,axis=3)),axis=(2,3))
    zz=6*np.max(np.abs(np.diff(p,n=2,axis=2)),axis=(2,3))
    xz=9*np.max(np.abs(np.diff(np.diff(p,axis=3),axis=2)),axis=(2,3))
    return (xx+2*xz+zz)/8

def choose_levels(bound,target=TARGET,maximum=8):
    if not np.isfinite(bound).all() or (bound<0).any() or not 0<target<=1:
        raise ValueError("adaptive error bound")
    levels=np.ones(bound.shape,dtype=np.uint8)
    if maximum not in LEVELS:raise ValueError('refinement limit')
    for n in (n for n in LEVELS[1:] if n<=maximum):
        levels[bound/levels.astype(np.float64)**2>target]=n
    return levels

def edge_rates(levels):
    left=levels.copy();right=levels.copy();bottom=levels.copy();top=levels.copy()
    left[:,1:]=np.maximum(levels[:,1:],levels[:,:-1])
    right[:,:-1]=np.maximum(levels[:,:-1],levels[:,1:])
    bottom[1:,:]=np.maximum(levels[1:,:],levels[:-1,:])
    top[:-1,:]=np.maximum(levels[:-1,:],levels[1:,:])
    return np.stack((left,right,bottom,top),axis=-1)

def line(a,b,segments):
    # All points are on the global fixed lattice; exclude terminal point
    # so the next polygon edge owns the corner exactly once.
    return [(a[0]+(b[0]-a[0])*i//segments,a[1]+(b[1]-a[1])*i//segments) for i in range(segments)]

@lru_cache(maxsize=1024)
def pattern(n,left,right,bottom,top):
    if n not in LEVELS or any(e not in LEVELS or e<n or e%n for e in (left,right,bottom,top)):
        raise ValueError("adaptive edge ratio")
    d=LATTICE//n
    tris=[]
    for z in range(n):
        for x in range(n):
            a=(x*d,z*d);b=(x*d,(z+1)*d);c=((x+1)*d,(z+1)*d);e=((x+1)*d,z*d)
            rates=(left//n if x==0 else 1,top//n if z==n-1 else 1,
                   right//n if x==n-1 else 1,bottom//n if z==0 else 1)
            if max(rates)==1:
                tris.extend(((a,b,c),(a,c,e)))
                continue
            ring=line(a,b,rates[0])+line(b,c,rates[1])+line(c,e,rates[2])+line(e,a,rates[3])
            mid=(a[0]+d//2,a[1]+d//2)
            tris.extend((mid,p,ring[(i+1)%len(ring)]) for i,p in enumerate(ring))
    q=np.asarray(tris,dtype=np.int32)
    det=(q[:,1,0]-q[:,0,0])*(q[:,2,1]-q[:,0,1])-(q[:,1,1]-q[:,0,1])*(q[:,2,0]-q[:,0,0])
    if (det>=0).any() or -det.sum()!=2*LATTICE**2:
        raise ValueError("adaptive pattern area")
    q.flags.writeable=False
    return q

def build_tile(s,levels,edges,x,z,limit=CELL_TRIANGLE_LIMIT):
    i=x*64-s.x0;j=z*64-s.z0
    if i<0 or j<0 or i+64>levels.shape[1] or j+64>levels.shape[0]:
        raise ValueError("adaptive tile extent")
    n=levels[j:j+64,i:i+64]
    e=edges[j:j+64,i:i+64]
    configs=np.concatenate((n[:,:,None],e),axis=2).reshape(-1,5)
    unique,inverse=np.unique(configs,axis=0,return_inverse=True)
    rows=[];count=0
    # Group identical patterns so topology allocation is vectorized.
    for k,c in enumerate(unique):
        mask=np.flatnonzero(inverse==k)
        template=pattern(*(int(v) for v in c))
        count+=len(mask)*len(template)
        if count>limit:return None,count
        origins=np.stack((mask%64,mask//64),axis=1).astype(np.int32)*LATTICE
        rows.append((template[None,:,:,:]+origins[:,None,None,:]).reshape(-1,3,2))
    q=np.concatenate(rows,axis=0)
    stride=64*LATTICE+1
    encoded=q[:,:,1]*stride+q[:,:,0]
    ids,idx=np.unique(encoded,return_inverse=True)
    u=(ids%stride).astype(np.float64)/LATTICE
    v=(ids//stride).astype(np.float64)/LATTICE
    h=s.evaluate(x*64+u,z*64+v)[0]
    vertices=np.stack((u,h,v),axis=1).astype("<f4")
    indices=idx.reshape(-1,3).astype("<u4")
    return (vertices,indices),count

def boundaries(vertices,indices):
    """Independent boundary topology from actual emitted triangles."""
    q=vertices[indices][:,:,[0,2]]
    sides={}
    for name,axis,value in (("left",0,0),("right",0,64),("bottom",1,0),("top",1,64)):
        segments=[]
        for a,b in ((0,1),(1,2),(2,0)):
            mask=(q[:,a,axis]==value)&(q[:,b,axis]==value)
            seg=np.sort(q[mask][:,[a,b],1-axis],axis=1)
            segments.append(seg)
        all_segments=np.concatenate(segments,axis=0)
        all_segments=all_segments[np.argsort(all_segments[:,0])]
        if not len(all_segments) or all_segments[0,0]!=0 or all_segments[-1,1]!=64 or (all_segments[:,1]<=all_segments[:,0]).any() or not np.array_equal(all_segments[:-1,1],all_segments[1:,0]):
            raise ValueError("adaptive incomplete cell boundary")
        sides[name]=all_segments
    return sides
