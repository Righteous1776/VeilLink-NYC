"""Bounded globally C1 Hermite surface for surveyed game ground.

Input is an authenticated, complete rectangular centimetre lattice.
Each shared node owns a single height and two first derivatives. The
mixed derivative is zero. Each bicubic patch's Bernstein controls lie
inside the range of its four measured corner heights. This avoids
overshoot without pointwise height clamps (which would break C1).
Not a structural surface classifier or a production terrain replacement.
"""
from dataclasses import dataclass
import math
import numpy as np

def limited_slope(a,b):
    a,b=np.asarray(a,dtype=np.float64),np.asarray(b,dtype=np.float64)
    same=(a*b)>0
    return np.divide(2*a*b,a+b,out=np.zeros_like(a),where=same)

def gradients(h):
    if h.ndim!=2 or min(h.shape)<2 or not np.isfinite(h).all():
        raise ValueError("survey lattice")
    dx=np.zeros_like(h,dtype=np.float64)
    dz=np.zeros_like(h,dtype=np.float64)
    dx[:,1:-1]=limited_slope(h[:,1:-1]-h[:,:-2],h[:,2:]-h[:,1:-1])
    dz[1:-1,:]=limited_slope(h[1:-1,:]-h[:-2,:],h[2:,:]-h[1:-1,:])
    dx[:,0]=h[:,1]-h[:,0]
    dx[:,-1]=h[:,-1]-h[:,-2]
    dz[0,:]=h[1,:]-h[0,:]
    dz[-1,:]=h[-1,:]-h[-2,:]
    corners=(h[:-1,:-1],h[:-1,1:],h[1:,:-1],h[1:,1:])
    lo=np.minimum.reduce(corners)
    hi=np.maximum.reduce(corners)
    scale=np.ones_like(h)
    # For every incident cell, constrain all three controls adjacent to
    # each corner. One common scale preserves shared edge derivatives.
    for zs,xs,sz,sx in ((slice(None,-1),slice(None,-1),1,1),
                         (slice(None,-1),slice(1,None),1,-1),
                         (slice(1,None),slice(None,-1),-1,1),
                         (slice(1,None),slice(1,None),-1,-1)):
        value=h[zs,xs]
        a=sx*dx[zs,xs]/3
        b=sz*dz[zs,xs]/3
        current=scale[zs,xs]
        for delta in (a,b,a+b):
            limit=np.ones_like(delta)
            np.divide(hi-value,delta,out=limit,where=delta>0)
            np.divide(lo-value,delta,out=limit,where=delta<0)
            np.minimum(current,np.clip(limit,0,1),out=current)
    return dx*scale,dz*scale

def basis(t):
    t=np.asarray(t,dtype=np.float64)
    t2=t*t;t3=t2*t
    return ((2*t3-3*t2+1,-2*t3+3*t2),(t3-2*t2+t,t3-t2),
            (6*t2-6*t,-6*t2+6*t),(3*t2-4*t+1,3*t2-2*t))

@dataclass(frozen=True)
class Surface:
    x0:int
    z0:int
    h:np.ndarray
    dx:np.ndarray
    dz:np.ndarray

    @classmethod
    def from_nodes(cls,nodes):
        if not nodes:
            raise ValueError("missing survey")
        x0=min(x for x,z in nodes);x1=max(x for x,z in nodes)
        z0=min(z for x,z in nodes);z1=max(z for x,z in nodes)
        if len(nodes)!=(x1-x0+1)*(z1-z0+1) or max(x1-x0,z1-z0)>3072:
            raise ValueError("incomplete or oversized survey")
        h=np.empty((z1-z0+1,x1-x0+1),dtype=np.float64)
        for (x,z),v in nodes.items():
            if not isinstance(v,int) or not -1000000<=v<=1000000:
                raise ValueError("invalid survey node")
            h[z-z0,x-x0]=v/100
        dx,dz=gradients(h)
        for a in (h,dx,dz):a.flags.writeable=False
        return cls(x0,z0,h,dx,dz)

    def indices(self,x,z):
        x,z=np.broadcast_arrays(np.asarray(x,dtype=np.float64)-self.x0,np.asarray(z,dtype=np.float64)-self.z0)
        if not np.isfinite(x).all() or not np.isfinite(z).all() or (x<0).any() or (z<0).any() or (x>self.h.shape[1]-1).any() or (z>self.h.shape[0]-1).any():
            raise ValueError("outside continuous surface")
        i=np.minimum(np.floor(x).astype(np.int64),self.h.shape[1]-2)
        j=np.minimum(np.floor(z).astype(np.int64),self.h.shape[0]-2)
        return i,j,x-i,z-j

    def evaluate_patch(self,i,j,u,v):
        bx,tx,dbx,dtx=basis(u)
        bz,tz,dbz,dtz=basis(v)
        value=gx=gz=0.
        for a in (0,1):
            for b in (0,1):
                h=self.h[j+b,i+a]
                x=self.dx[j+b,i+a]
                z=self.dz[j+b,i+a]
                value=value+h*bx[a]*bz[b]+x*tx[a]*bz[b]+z*bx[a]*tz[b]
                gx=gx+h*dbx[a]*bz[b]+x*dtx[a]*bz[b]+z*dbx[a]*tz[b]
                gz=gz+h*bx[a]*dbz[b]+x*tx[a]*dbz[b]+z*bx[a]*dtz[b]
        return value,gx,gz

    def evaluate(self,x,z):
        return self.evaluate_patch(*self.indices(x,z))

    def linear(self,x,z):
        i,j,u,v=self.indices(x,z)
        a,b,c,d=self.h[j,i],self.h[j,i+1],self.h[j+1,i],self.h[j+1,i+1]
        return np.where(u>=v,a+(b-a)*u+(d-b)*v,a+(d-c)*u+(c-a)*v)

    def control_bounds(self):
        h=self.h
        corners=(h[:-1,:-1],h[:-1,1:],h[1:,:-1],h[1:,1:])
        lo,hi=np.minimum.reduce(corners),np.maximum.reduce(corners)
        excess=0.
        for zs,xs,sz,sx in ((slice(None,-1),slice(None,-1),1,1),(slice(None,-1),slice(1,None),1,-1),
                            (slice(1,None),slice(None,-1),-1,1),(slice(1,None),slice(1,None),-1,-1)):
            value=h[zs,xs]
            a=sx*self.dx[zs,xs]/3
            b=sz*self.dz[zs,xs]/3
            for c in (value,value+a,value+b,value+a+b):
                excess=max(excess,float(np.max(c-hi)),float(np.max(lo-c)))
        return excess

    def mesh(self,x,z,subdivision=2):
        if subdivision not in (1,2,4):
            raise ValueError("unsupported tessellation")
        axis=np.arange(64*subdivision+1,dtype=np.float64)/subdivision
        X,Z=np.meshgrid(x*64+axis,z*64+axis)
        return self.evaluate(X,Z)[0].astype("<f4")

def mesh_height(h,u,v):
    i=np.minimum(np.floor(u).astype(np.int64),h.shape[1]-2)
    j=np.minimum(np.floor(v).astype(np.int64),h.shape[0]-2)
    a,b,c,d=h[j,i],h[j,i+1],h[j+1,i],h[j+1,i+1]
    u,v=u-i,v-j
    return np.where(u>=v,a+(b-a)*u+(d-b)*v,a+(d-c)*u+(c-a)*v)

def slope_jumps(h,step):
    """Euclidean gradient difference across all triangle/quad edges.
    The diagonal is shared by both triangles; there is no invented
    smoothing of hard classified structure edges in this metric.
    """
    h=np.asarray(h,dtype=np.float64)
    a,b,c,d=h[:-1,:-1],h[:-1,1:],h[1:,:-1],h[1:,1:]
    ax,az=(b-a)/step,(d-b)/step
    bx,bz=(d-c)/step,(c-a)/step
    diagonal=np.hypot(ax-bx,az-bz).ravel()
    vertical=np.hypot(ax[:,:-1]-bx[:,1:],az[:,:-1]-bz[:,1:]).ravel()
    horizontal=np.hypot(bx[:-1,:]-ax[1:,:],bz[:-1,:]-az[1:,:]).ravel()
    return np.concatenate((diagonal,vertical,horizontal))

def stats(values):
    a=np.asarray(values,dtype=np.float64).ravel()
    if not len(a) or not np.isfinite(a).all():raise ValueError("metric values")
    return dict(samples=len(a),mean=float(np.mean(a)),p50=float(np.percentile(a,50)),
                p95=float(np.percentile(a,95)),p99=float(np.percentile(a,99)),maximum=float(np.max(a)))

def profile(surface,x,z,dx,dz,length,step=.25):
    if not all(math.isfinite(v) for v in (x,z,dx,dz,length,step)) or not 0<length<=1000 or not 0<step<=1 or abs(math.hypot(dx,dz)-1)>1e-5:
        raise ValueError("profile extent")
    t=np.linspace(0,length,math.ceil(length/step)+1)
    X=x+dx*t;Z=z+dz*t
    y,gx,gz=surface.evaluate(X,Z)
    old=surface.linear(X,Z)
    before=np.diff(old)/np.diff(t)
    after=np.diff(y)/np.diff(t)
    return dict(distance=t,old=old,smooth=y,grade=gx*dx+gz*dz,
                oldGradeChange=np.abs(np.diff(before)),newGradeChange=np.abs(np.diff(after)))
