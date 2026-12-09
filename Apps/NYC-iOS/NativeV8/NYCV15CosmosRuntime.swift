import Foundation

enum V15CosmosEvent: Equatable {
    case arrived(String)
    case recharged(Int)
    case returned
    case equipped(V15CosmosTool)
    case opened
    case arranging
    case correction
    case placed
    case completed(Int)
    case reviewed
    case closed
}
struct V15CosmosSnapshot: Equatable {
    let profile: V15CosmosProfile
    let current: V15CosmosNode
    let route: V15CosmosRoute?
    let restRoute: V15CosmosRoute?
    var freeEnergy: Int { profile.energy }
    var isBusy: Bool { profile.session != nil }
}
/// Scene admission is an explicit, virtual chart transaction. There are no
/// trajectories, physical launch procedures, real-world locations or projectile simulation.
final class V15CosmosRuntime {
    let catalog: V15CosmosCatalog
    private let store: V15CosmosStore
    private(set) var profile: V15CosmosProfile
    private(set) var destination: String?
    init(catalog: V15CosmosCatalog, store: V15CosmosStore) throws {
        self.catalog = catalog
        self.store = store
        profile = try store.load(catalog:catalog)
    }
    var snapshot: V15CosmosSnapshot {
        // Profile admission guarantees the current node exists.
        .init(profile:profile,current:catalog.node(profile.location)!,
              route:destination.flatMap { catalog.route(from:profile.location,to:$0) },
              restRoute:catalog.nearestRest(from:profile.location))
    }
    private func commit(_ candidate: V15CosmosProfile) throws {
        guard candidate != profile else { return }
        guard profile.revision < 1_000_000_000 else { throw V15CosmosFault.revisionLimit }
        var next = candidate
        next.revision = profile.revision + 1
        try store.save(next,catalog:catalog)
        profile = next
    }
    func select(_ id: String?) throws {
        if let id, catalog.node(id) == nil { throw V15CosmosFault.noRoute }
        destination = id
    }
    func move(_ id: String) throws -> V15CosmosEvent {
        guard profile.session == nil else { throw V15CosmosFault.busy }
        guard let link = catalog.neighbors(profile.location).first(where: { $0.node.id == id }) else {
            throw V15CosmosFault.noRoute
        }
        guard profile.energy >= link.cost else { throw V15CosmosFault.insufficientEnergy }
        var next = profile
        next.energy -= link.cost
        next.visit(id)
        next.addJournal(.arrival,id,link.cost)
        try commit(next)
        if destination == id { destination = nil }
        return .arrived(id)
    }
    func followRoute() throws -> V15CosmosEvent {
        guard let route = snapshot.route, route.nodes.count >= 2 else {
            throw V15CosmosFault.noRoute
        }
        return try move(route.nodes[1])
    }
    func recharge() throws -> V15CosmosEvent {
        guard profile.session == nil else { throw V15CosmosFault.busy }
        guard snapshot.current.rest else { throw V15CosmosFault.unavailable }
        let delta = 100 - profile.energy
        var next = profile
        next.energy = 100
        if delta > 0 { next.addJournal(.recharge,profile.location,delta) }
        try commit(next)
        return .recharged(delta)
    }
    /// An explicit reset of the fictional activity, not a physical movement model.
    /// No score is lost or added. A stranded player cannot be locked out.
    func returnToCampus() throws -> V15CosmosEvent {
        guard profile.session == nil else { throw V15CosmosFault.busy }
        var next = profile
        next.location = catalog.start
        next.energy = 100
        next.addJournal(.recovery,catalog.start)
        try commit(next)
        destination = nil
        return .returned
    }
    func equip(_ tool: V15CosmosTool) throws -> V15CosmosEvent {
        guard profile.session == nil else { throw V15CosmosFault.busy }
        guard profile.tools.contains(tool) else { throw V15CosmosFault.unavailable }
        var next = profile
        if next.equipped != tool {
            next.equipped = tool
            next.addJournal(.equipment,tool.rawValue)
            try commit(next)
        }
        return .equipped(tool)
    }
    func openExhibit() throws -> V15CosmosEvent {
        guard profile.session == nil else { throw V15CosmosFault.busy }
        guard let exhibit = snapshot.current.exhibit else { throw V15CosmosFault.unavailable }
        guard exhibit.tool == profile.equipped else { throw V15CosmosFault.wrongTool }
        var next = profile
        next.session = .init(exhibitID:exhibit.id)
        try commit(next)
        return .opened
    }
    func beginArrangement() throws -> V15CosmosEvent {
        guard var session = profile.session, let exhibit = snapshot.current.exhibit,
              session.begin(exhibit:exhibit) else { throw V15CosmosFault.unavailable }
        var next = profile
        next.session = session
        try commit(next)
        return .arranging
    }
    func place(_ glyph: V15CosmosGlyph) throws -> V15CosmosEvent {
        guard var session = profile.session, let exhibit = snapshot.current.exhibit else {
            throw V15CosmosFault.unavailable
        }
        var next = profile
        let result = session.place(glyph,exhibit:exhibit)
        next.session = session
        let event: V15CosmosEvent
        switch result {
        case .rejected: throw V15CosmosFault.unavailable
        case .correction: event = .correction
        case .accepted: event = .placed
        case .completed: event = .completed(next.record(session,exhibit:exhibit))
        }
        try commit(next)
        return event
    }
    func review() throws -> V15CosmosEvent {
        guard var session = profile.session, session.review() else {
            throw V15CosmosFault.unavailable
        }
        var next = profile
        next.session = session
        try commit(next)
        return .reviewed
    }
    func closeExhibit() throws -> V15CosmosEvent {
        guard profile.session != nil else { throw V15CosmosFault.unavailable }
        var next = profile
        next.session = nil
        try commit(next)
        return .closed
    }
}
