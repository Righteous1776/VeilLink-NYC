import SwiftUI

struct V15PavilionMap:View {
    let state:V13InteriorState
    let completed:UInt32
    let language:V14Language
    let width,height:Double
    var route:V15IndoorPath?=nil

    var body:some View{
        VStack(alignment:.leading,spacing:4){
            Text(state.courtActive ? (language == .simplifiedChinese ? "公共活动场地":"RECREATION COURT"):state.hospitalRoom.map{language == .simplifiedChinese ? $0.chinese:$0.title} ?? (state.lodgingRoom ? "ROOM "+String(state.lodging?.room ?? 0):state.directRetail ? (language == .simplifiedChinese ? "城市商店":"CITY MARKET"):language.text(state.room.title)))
                .font(.system(size:11,weight:.bold)).lineLimit(1)
                .frame(width:width,alignment:.leading)
            Canvas{context,size in
                let floor=state.floorPlan()
                let bounds=floor.bounds
                let scale=min((size.width-16)/bounds.width,(size.height-16)/bounds.height)
                guard scale>0 else{return}
                let origin=CGPoint(x:size.width/2-bounds.midX*scale,y:size.height/2-bounds.midY*scale)
                func project(_ x:CGFloat,_ z:CGFloat)->CGPoint{
                    CGPoint(x:origin.x+x*scale,y:origin.y+z*scale)
                }
                func projectRect(_ rect:CGRect)->CGRect{
                    CGRect(origin:project(rect.minX,rect.minY),size:CGSize(width:rect.width*scale,height:rect.height*scale))
                }
                var walkable=Path()
                for rect in floor.walkable{walkable.addRect(projectRect(rect))}
                context.fill(walkable,with:.color(Color(red:0.29,green:0.35,blue:0.41)))
                for obstacle in floor.obstacles{
                    context.fill(Path(projectRect(obstacle)),with:.color(.black.opacity(0.75)))
                }

                if state.room == .cafe && state.sourceLayout==15{
                    for fixture in V15RetailLayout.fixtures{
                        let marker=project(fixture.approach.x,fixture.approach.z)
                        let rect=CGRect(x:marker.x-3,y:marker.y-3,width:6,height:6)
                        context.fill(Path(ellipseIn:rect),with:.color(V15RetailCopy.color(fixture.department.color)))
                    }
                    let checkout=project(V15RetailLayout.checkout.x,V15RetailLayout.checkout.z)
                    let marker=CGRect(x:checkout.x-3,y:checkout.y-3,width:6,height:6)
                    context.fill(Path(ellipseIn:marker),with:.color(.yellow))
                }
                if state.room == .lobby && state.sourceLayout==15 && state.hospitalRoom==nil && !state.courtActive{
                    let reception=project(V15LodgingLayout.reception.x,V15LodgingLayout.reception.y)
                    context.fill(Path(ellipseIn:CGRect(x:reception.x-3,y:reception.y-3,width:6,height:6)),with:.color(.yellow))
                    if V15HospitalAccess.available && state.lodging==nil{
                        let p=project(V15HospitalAccess.lobby.x,V15HospitalAccess.lobby.y)
                        context.fill(Path(ellipseIn:CGRect(x:p.x-3,y:p.y-3,width:6,height:6)),with:.color(.mint))
                    }
                    if V15CivicCourt.installed != nil && state.lodging==nil{
                        let p=project(V15CivicCourt.lobby.x,V15CivicCourt.lobby.y)
                        context.fill(Path(ellipseIn:CGRect(x:p.x-3,y:p.y-3,width:6,height:6)),with:.color(.cyan))
                    }
                    for door in V15LodgingLayout.doors{
                        let p=project(door.approach.x,door.approach.y)
                        context.fill(Path(ellipseIn:CGRect(x:p.x-2,y:p.y-2,width:4,height:4)),with:.color(.cyan))
                    }
                }
                if state.lodgingRoom{
                    let p=project(V15LodgingLayout.rest.x,V15LodgingLayout.rest.y)
                    context.fill(Path(ellipseIn:CGRect(x:p.x-3,y:p.y-3,width:6,height:6)),with:.color(.mint))
                }
                if let grid=state.hospitalGrid,let end=grid.exit{
                    let p=project(end.x,end.y)
                    context.fill(Path(ellipseIn:CGRect(x:p.x-3,y:p.y-3,width:6,height:6)),with:.color(.mint))
                }
                if let route,let first=route.points.first{
                    var line=Path();line.move(to:project(first.x,first.z))
                    for point in route.points.dropFirst(){line.addLine(to:project(point.x,point.z))}
                    context.stroke(line,with:.color(.black.opacity(0.85)),style:StrokeStyle(lineWidth:4,lineCap:.round,lineJoin:.round))
                    context.stroke(line,with:.color(.yellow),style:StrokeStyle(lineWidth:2,lineCap:.round,lineJoin:.round,dash:[4,2]))
                    if let progress=V15IndoorRouteProgress(path:route,position:.init(x:state.x,z:state.z)),
                       !progress.reached, progress.segmentCount>1 {
                        let next=project(progress.nextPoint.x,progress.nextPoint.z)
                        let marker=Path(ellipseIn:CGRect(x:next.x-3,y:next.y-3,width:6,height:6))
                        context.fill(marker,with:.color(.yellow))
                        context.stroke(marker,with:.color(.black),lineWidth:1)
                    }
                }
                let player=project(state.x,state.z)
                context.fill(Path(ellipseIn:CGRect(x:player.x-3,y:player.y-3,width:6,height:6)),with:.color(.white))

                let tour=V15PavilionTour(completed:completed,room:state.room)
                let fallback=state.courtGrid?.entry ?? state.hospitalGrid?.entry ?? (state.hospitalRoom==nil ? (state.directRetail ? state.navigation?.entry:tour.mapTarget(in:state)):nil)
                // The ring must identify the chosen route destination, not an
                // unrelated default pavilion stop or ward entrance.
                let destination=route.flatMap{$0.points.last}.map{CGPoint(x:$0.x,y:$0.z)} ?? fallback.map{CGPoint(x:$0.x,y:$0.y)}
                if let target=destination{
                    let p=project(target.x,target.y)
                    let ring=Path(ellipseIn:CGRect(x:p.x-6,y:p.y-6,width:12,height:12))
                    context.stroke(ring,with:.color(.black),lineWidth:4)
                    context.stroke(ring,with:.color(.yellow),lineWidth:2)
                }
            }.frame(width:width,height:height)
                .background(Color(red:0.09,green:0.12,blue:0.15),in:RoundedRectangle(cornerRadius:10))
        }.padding(6).background(.black.opacity(0.64),in:RoundedRectangle(cornerRadius:13))
            .allowsHitTesting(false)
            .accessibilityElement(children:.ignore)
            .accessibilityLabel(language.text("Pavilion map"))
            .accessibilityValue(language.text(state.room.title))
            .accessibilityIdentifier("nyc.interior.map")
    }
}
