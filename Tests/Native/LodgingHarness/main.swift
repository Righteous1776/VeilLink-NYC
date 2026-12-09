import Foundation
precondition(V15LodgingLayout.validate(corridor:V14InteriorNavigation.hotel.clear,room:V14InteriorNavigation.apartment.clear))
var state=V13InteriorState(x:V15LodgingLayout.reception.x,z:V15LodgingLayout.reception.y,sourceLayout:15)
precondition(state.valid && state.interaction == .lodging(.checkIn))
precondition(state.interact() == .lodging(.checkIn))
precondition(state.lodging?.valid==true && state.lodging?.room==nil)
let door=V15LodgingLayout.door(202)!
state.x=door.approach.x;state.z=door.approach.y
precondition(state.interact() == .lodging(.enter(202)))
precondition(state.valid && state.lodgingRoom && state.lodging?.room==202)
state.x=V15LodgingLayout.rest.x;state.z=V15LodgingLayout.rest.y
precondition(state.interact() == .lodging(.rest))
precondition(state.lodging?.rested==true && state.interact() == .none)
let data=try JSONEncoder().encode(state)
let restored=try JSONDecoder().decode(V13InteriorState.self,from:data)
precondition(restored==state && restored.valid)
state.x=V15LodgingLayout.roomEntry.x;state.z=V15LodgingLayout.roomEntry.y
precondition(state.interact() == .lodging(.leave(202)))
precondition(state.room == .lobby && state.x==door.approach.x && state.z==door.approach.y)
let other=V15LodgingLayout.door(201)!
state.x=other.approach.x;state.z=other.approach.y
precondition(state.interact() == .none)
state.x=V15LodgingLayout.reception.x;state.z=V15LodgingLayout.reception.y
precondition(state.interact() == .lodging(.checkOut) && state.lodging==nil)
precondition(state.valid)
let grid=V14InteriorNavigation.hotel
state.x=grid.amenity.x;state.z=grid.amenity.y
precondition(state.interaction == .amenity)
state.x=grid.exit.x;state.z=grid.exit.y
precondition(state.interaction == .door(.gallery))
print("V15 physical lodging check-in, door, room rest and exit passed")
