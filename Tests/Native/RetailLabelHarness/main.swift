import Foundation
let catalog=try V15RetailCatalog.standard()
guard let layout=V15RetailLabelLayout.build(catalog:catalog) else{fatalError("label assembly")}
precondition(layout.valid && layout.tiles.count==21 && layout.triangles==42)
precondition(MemoryLayout<V15RetailLabelVertex>.stride==32)
for (index,tile) in layout.tiles.enumerated(){
    precondition(index==tile.index)
    let vs=layout.vertices[(index*6)..<(index*6+6)]
    precondition(vs.allSatisfy{$0.valid && $0.uv.x>=tile.uv.x && $0.uv.x<=tile.uv.z && $0.uv.y>=tile.uv.y && $0.uv.y<=tile.uv.w})
    for other in layout.tiles where tile.index != other.index{
        let overlap=tile.pixelRect.intersection(other.pixelRect)
        precondition(overlap.isNull || overlap.width==0 || overlap.height==0)
    }
}
precondition(layout.tiles.filter{$0.detail.contains(" CR  /  ")}.count==16)
precondition(layout.tiles.contains{$0.title=="CHECKOUT"})
precondition(layout.vertices==V15RetailLabelLayout.build(catalog:catalog)?.vertices)
print("V15 retail label layout passed")
