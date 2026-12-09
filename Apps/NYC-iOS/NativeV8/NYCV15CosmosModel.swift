import SwiftUI

final class V15CosmosModel: ObservableObject {
    @Published private(set) var snapshot: V15CosmosSnapshot?
    @Published private(set) var event: V15CosmosEvent?
    @Published private(set) var fault: V15CosmosFault?
    private var runtime: V15CosmosRuntime?
    private var attempted = false
    var catalog: V15CosmosCatalog? { runtime?.catalog }
    func load() {
        guard !attempted else { return }
        attempted = true
        do {
            let catalog = try V15CosmosCatalog.standard()
            guard let root = FileManager.default.urls(for:.applicationSupportDirectory,
                                                       in:.userDomainMask).first else {
                throw V15CosmosFault.unavailable
            }
            let url = root.appendingPathComponent("NYC-Player",isDirectory:true)
                .appendingPathComponent("CosmosChart-v1.json")
            runtime = try V15CosmosRuntime(catalog:catalog,store:.init(url:url))
            snapshot = runtime?.snapshot
            fault = nil
        } catch {
            fault = error as? V15CosmosFault ?? .protectedSave
        }
    }
    func select(_ id: String?) {
        guard let runtime else { return }
        do {
            try runtime.select(id)
            snapshot = runtime.snapshot
            fault = nil
        } catch {
            fault = error as? V15CosmosFault ?? .unavailable
        }
    }
    private func perform(_ body: (V15CosmosRuntime) throws -> V15CosmosEvent) {
        guard let runtime else { return }
        do {
            let next = try body(runtime)
            snapshot = runtime.snapshot
            event = next
            fault = nil
        } catch {
            fault = error as? V15CosmosFault ?? .protectedSave
        }
    }
    func move(_ id:String) { perform { try $0.move(id) } }
    func follow() { perform { try $0.followRoute() } }
    func recharge() { perform { try $0.recharge() } }
    func home() { perform { try $0.returnToCampus() } }
    func equip(_ tool:V15CosmosTool) { perform { try $0.equip(tool) } }
    func open() { perform { try $0.openExhibit() } }
    func begin() { perform { try $0.beginArrangement() } }
    func place(_ glyph:V15CosmosGlyph) { perform { try $0.place(glyph) } }
    func review() { perform { try $0.review() } }
    func close() { perform { try $0.closeExhibit() } }
}
enum V15CosmosCopy {
    static func regionColor(_ region: V15CosmosRegion) -> Color {
        switch region {
        case .campus: return .mint
        case .nebula: return .purple
        case .archive: return .blue
        case .garden: return .yellow
        }
    }
    static func title(_ node: V15CosmosNode, chinese: Bool) -> String {
        chinese ? node.chinese : node.title
    }
    static func tool(_ tool: V15CosmosTool, chinese: Bool) -> String {
        chinese ? tool.chinese : tool.title
    }
    static func event(_ event: V15CosmosEvent, catalog: V15CosmosCatalog, chinese: Bool) -> String {
        switch event {
        case .arrived(let id):
            let name = catalog.node(id).map { title($0,chinese:chinese) } ?? id
            return (chinese ? "到达 · " : "Arrived · ") + name
        case .recharged(let amount):
            return chinese ? "恢复 \(amount) 点游戏能量" : "Restored \(amount) game energy"
        case .returned: return chinese ? "返回探索园区" : "Returned to campus"
        case .equipped(let item):
            return (chinese ? "已装备 · " : "Equipped · ") + tool(item,chinese:chinese)
        case .opened: return chinese ? "展览已打开" : "Exhibit opened"
        case .arranging: return chinese ? "开始排列图案" : "Arrange the pattern"
        case .correction: return chinese ? "再试一次" : "Try another symbol"
        case .placed: return chinese ? "图案正确" : "Symbol matched"
        case .completed(let score):
            return chinese ? "展品完成 · +\(score) 收藏分" : "Exhibit complete · +\(score) collection score"
        case .reviewed: return chinese ? "重新查看展品" : "Review exhibit"
        case .closed: return chinese ? "已关闭展品" : "Exhibit closed"
        }
    }
    static func fault(_ fault: V15CosmosFault, chinese: Bool) -> String {
        switch fault {
        case .catalog: return chinese ? "星图目录无效" : "Invalid chart catalog"
        case .profile: return chinese ? "存档校验失败" : "Profile rejected"
        case .protectedSave: return chinese ? "存档保护或写入失败" : "Save protected or write failed"
        case .incompatible: return chinese ? "星图版本不兼容" : "Chart version incompatible"
        case .unavailable: return chinese ? "当前不可用" : "Unavailable"
        case .insufficientEnergy: return chinese ? "游戏能量不足" : "Not enough game energy"
        case .wrongTool: return chinese ? "请选择展品要求的道具" : "Select the exhibit instrument"
        case .busy: return chinese ? "请先关闭展品" : "Close the exhibit first"
        case .noRoute: return chinese ? "没有可用路线" : "No chart route"
        case .revisionLimit: return chinese ? "存档达到版本上限" : "Save revision limit"
        }
    }
    static func journal(_ row: V15CosmosJournalRow, catalog: V15CosmosCatalog, chinese: Bool) -> String {
        let subject: String
        if let node = catalog.node(row.subject) { subject = title(node,chinese:chinese) }
        else if let exhibit = catalog.exhibits.first(where:{$0.id == row.subject}) {
            subject = chinese ? exhibit.chinese : exhibit.title
        } else if let item = V15CosmosTool(rawValue:row.subject) { subject = tool(item,chinese:chinese) }
        else { subject = row.subject }
        switch row.kind {
        case .arrival: return (chinese ? "到达 " : "Arrival ") + subject
        case .recharge: return (chinese ? "恢复 " : "Restored ") + String(row.amount)
        case .recovery: return chinese ? "返回园区" : "Campus return"
        case .discovery: return (chinese ? "发现 " : "Discovery ") + subject
        case .equipment: return (chinese ? "装备 " : "Equipment ") + subject
        case .replay: return (chinese ? "再次完成 " : "Revisited ") + subject
        }
    }
}
