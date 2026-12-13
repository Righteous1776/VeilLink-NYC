import Foundation

// Points, not pixels. GeometryReader supplies the safe-area viewport.
struct V10HUDLayout {
    let compact:Bool
    let modeColumns:Int
    let stick:Double
    let pedalWidth:Double
    let pedalHeight:Double
    let modeSize:Double
    let mapWidth:Double
    let mapHeight:Double
    let spacing:Double
    let padding:Double
    init(width:Double,height:Double){
        compact=width<680 || height<320
        modeColumns=width<680 ? 3:6
        stick=compact ? 88:112
        pedalWidth=compact ? 52:64
        pedalHeight=compact ? 72:94
        modeSize=44
        mapWidth=compact ? 112:146
        mapHeight=compact ? 64:88
        spacing=compact ? 5:8
        padding=compact ? 8:16
    }
    var modeWidth:Double {Double(modeColumns)*modeSize+Double(modeColumns-1)*4}
    var minimumBottomWidth:Double {stick+modeWidth+2*pedalWidth+18+4*spacing+2*padding}
    // Symmetric flight controls use the existing safe-area footprint; no
    // tall pedal row or floating yaw button strip is needed.
    // The single wheel launcher is adjacent to the lower-right edge of
    // the movement stick, not over the independent gas/brake or flight axes.
    static let rideButtonSize:Double=48
    func rideButtonCenter(width:Double,height:Double)->SIMD2<Double>{
        let half=Self.rideButtonSize/2
        let preferredX=padding+stick+spacing+half
        let preferredY=height-spacing-half
        return SIMD2(max(half,min(width-half,preferredX)),
                     max(half,min(height-half,preferredY)))
    }
    var flightStick:Double{stick}
    var minimumFlightBottomWidth:Double{2*flightStick+modeWidth+4*spacing+2*padding}
}
