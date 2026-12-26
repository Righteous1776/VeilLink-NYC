import Foundation

/// Camera-space sphere test for the same six clip planes used by exterior
/// vertex shaders. A sphere crossing any plane is retained conservatively.
enum V15FrustumPlanes {
    static func intersects(depth:Float,horizontal:Float,vertical:Float,
                           radius:Float,aspect:Float,nearPlane:Float)->Bool {
        let h=aspect/1.7320508,v:Float=1/1.7320508
        return depth+radius>=nearPlane && depth-radius<=1600 &&
          abs(horizontal)-depth*h<=radius*sqrt(1+h*h) &&
          abs(vertical)-depth*v<=radius*sqrt(1+v*v)
    }
}
