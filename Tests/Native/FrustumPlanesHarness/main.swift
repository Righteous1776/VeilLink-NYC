import Foundation

// Independently project the box corners using the exterior vertex shader's
// homogeneous clip equations, then check the six clipping half-spaces.
func boxCouldContribute(center:SIMD3<Float>,half:SIMD3<Float>,aspect:Float,near:Float)->Bool {
    let far:Float=1600
    var outsideCounts=Array(repeating:0,count:6)
    for sx:Float in [-1,1] {
        for sy:Float in [-1,1] {
            for sz:Float in [-1,1] {
                let point=center+half*SIMD3(sx,sy,sz)
                let w=point.z
                let x=point.x*1.7320508/aspect,y=point.y*1.7320508
                let z=point.z*far/(far-near)-far*near/(far-near)
                let outside=[x < -w,x>w,y < -w,y>w,z<0,z>w]
                for i in outside.indices where outside[i]{outsideCounts[i]+=1}
            }
        }
    }
    return !outsideCounts.contains(8)
}

var cases=0,culled=0,possible=0
for aspect:Float in [0.1,0.5,1,1.33,1.78,2.4,4] {
    for near:Float in [0.08,0.5] {
        for depth:Float in [-50,-1,0,0.08,0.5,1,50,600,1599,1600,1601,1640] {
            let edge=max(depth,0)/1.7320508
            for h:Float in [-2,-1.01,-1,0,1,1.01,2] {
                for v:Float in [-2,-1.01,-1,0,1,1.01,2] {
                    for half in [SIMD3<Float>(0.01,0.02,0.03),SIMD3<Float>(1,2,3),SIMD3<Float>(20,40,80)] {
                        let center=SIMD3<Float>(h*edge*aspect,v*edge,depth)
                        let radius=sqrt(half.x*half.x+half.y*half.y+half.z*half.z)+1
                        let kept=V15FrustumPlanes.intersects(depth:center.z,horizontal:center.x,vertical:center.y,
                                                            radius:radius,aspect:aspect,nearPlane:near)
                        let mayContribute=boxCouldContribute(center:center,half:half,aspect:aspect,near:near)
                        precondition(kept || !mayContribute,"sphere cull dropped a potentially visible box")
                        cases+=1
                        if !kept{culled+=1}
                        if mayContribute{possible+=1}
                    }
                }
            }
        }
    }
}
precondition(culled>0 && possible>0)
print("V15_FRUSTUM_PLANE_PARITY PASS cases=\(cases) culled=\(culled) potentiallyVisible=\(possible)")
