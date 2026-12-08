import Foundation

/// Immutable decoded pack identity (not a cryptographic release signature).
struct V15CellRevision:Equatable{
    let massing,ground:String
}
enum V15PublicationGate{
    static func pairs<K:Hashable>(massing:[K:String],ground:[K:String])->[K:V15CellRevision]{
        var result=[K:V15CellRevision]()
        for (id,m) in massing{if let g=ground[id]{result[id]=V15CellRevision(massing:m,ground:g)}}
        return result
    }
    static func matching<K:Hashable>(expected:[K:V15CellRevision],installed:[K:V15CellRevision])->Set<K>{
        Set(expected.compactMap{(k,v) in installed[k]==v ? k:nil})
    }
    static func hasStale<K:Hashable>(expected:[K:V15CellRevision],installed:[K:V15CellRevision])->Bool{
        expected.contains{(k,v) in installed[k].map{$0 != v} == true}
    }
}
