import SwiftUI

final class V15ArchiveModel: ObservableObject {
    @Published private(set) var profile: V15ArchiveProfile?
    @Published private(set) var summary: V15ArchiveSummary?
    @Published private(set) var fault: V15ArchiveFault?
    @Published var query=V15ArchiveQuery()
    private var runtime: V15ArchiveRuntime?
    private var attempted=false
    var catalog: V15ArchiveCatalog? { runtime?.catalog }
    var results: [V15ArchiveEntry] {
        guard let runtime else { return [] }
        return query.results(catalog:runtime.catalog,profile:runtime.profile)
    }
    var selected: V15ArchiveEntry? {
        guard let runtime,let selected=runtime.profile.selected else { return nil }
        return runtime.catalog.entry(selected)
    }
    var comparison: [V15ArchiveEntry] {
        guard let runtime else { return [] }
        return runtime.profile.comparison.compactMap{runtime.catalog.entry($0)}
    }
    func load(discoveries: Int) {
        guard !attempted else { acknowledge(discoveries);return }
        attempted=true
        do {
            let catalog=try V15ArchiveCatalog.standard()
            guard let root=FileManager.default.urls(for:.applicationSupportDirectory,in:.userDomainMask).first else {
                throw V15ArchiveFault.unavailable
            }
            let url=root.appendingPathComponent("NYC-Player",isDirectory:true)
                .appendingPathComponent("PropArchive-v1.json")
            let runtime=try V15ArchiveRuntime(catalog:catalog,store:.init(url:url))
            self.runtime=runtime
            try runtime.acknowledge(discoveries)
            publish(runtime)
        } catch {
            fault=error as? V15ArchiveFault ?? .protectedSave
        }
    }
    private func publish(_ runtime: V15ArchiveRuntime) {
        profile=runtime.profile
        summary=runtime.summary
        fault=nil
    }
    private func change(_ action:(V15ArchiveRuntime)throws->Void) {
        guard let runtime else{return}
        do {
            try action(runtime)
            publish(runtime)
        } catch {
            fault=error as? V15ArchiveFault ?? .protectedSave
        }
    }
    func acknowledge(_ value:Int){change{try $0.acknowledge(value)}}
    func select(_ id:String?){change{try $0.select(id)}}
    func claim(_ id:String){change{try $0.claim(id)}}
    func favorite(_ id:String){change{try $0.favorite(id)}}
    func compare(_ id:String){change{try $0.compare(id)}}
    func clearComparison(){change{try $0.clearComparison()}}
    func sort(_ value:V15ArchiveSort){change{try $0.sort(value)}}
    func display(_ id:String,value:V15ArchiveDisplay){change{try $0.display(id,value:value)}}
    func resetQuery(){query = .init()}
}
enum V15ArchiveCopy {
    static func title(_ item:V15ArchiveEntry,chinese:Bool)->String {
        chinese ? item.chinese:item.title
    }
    static func color(_ palette:V15ArchiveColor,finish:V15ArchiveFinish)->Color {
        let rgb=finish.transform(palette.rgb)
        return Color(red:rgb.x,green:rgb.y,blue:rgb.z)
    }
    static func fault(_ fault:V15ArchiveFault,chinese:Bool)->String {
        switch fault {
        case .catalog:return chinese ? "展品目录无效":"Invalid catalogue"
        case .unavailable:return chinese ? "展品不可用":"Exhibit unavailable"
        case .locked:return chinese ? "尚未解锁":"Exhibit locked"
        case .invalidProfile:return chinese ? "档案存档校验失败":"Archive profile rejected"
        case .protectedSave:return chinese ? "原始存档受保护或写入失败":"Original save protected or write failed"
        case .capacity:return chinese ? "存档容量或版本达到上限":"Archive capacity limit"
        }
    }
    static func sort(_ value:V15ArchiveSort,chinese:Bool)->String {
        switch value {
        case .catalogue:return chinese ? "目录顺序":"Catalogue order"
        case .title:return chinese ? "名称":"Title"
        case .family:return chinese ? "系列":"Family"
        case .unlock:return chinese ? "解锁条件":"Unlock condition"
        }
    }
    static func filter(_ value:V15ArchiveFilter,chinese:Bool)->String {
        switch value {
        case .all:return chinese ? "全部":"All"
        case .available:return chinese ? "可解锁":"Available"
        case .collected:return chinese ? "已收藏":"Collected"
        case .favorites:return chinese ? "书签":"Bookmarks"
        }
    }
}
