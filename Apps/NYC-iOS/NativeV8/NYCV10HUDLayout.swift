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
    var flightStick:Double{stick}
    var minimumFlightBottomWidth:Double{2*flightStick+modeWidth+4*spacing+2*padding}
}
