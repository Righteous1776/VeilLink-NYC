import Foundation

/// Cheap startup gate for immutable V13 source assets. Content hashes are
/// still checked by the individual loaders before GPU upload.
enum V13OfflineAssets {
    struct Rule {
        let name:String
        let minBytes,maxBytes:Int
    }
    static let rules:[Rule] = [
        .init(name:"source-artwork.index.json",minBytes:1,maxBytes:65536),
        .init(name:"billboards.rgba",minBytes:4194312,maxBytes:4194312),
        .init(name:"plates.rgba",minBytes:174768,maxBytes:174768),
        .init(name:"stores.rgba",minBytes:1310700,maxBytes:1310700),
        .init(name:"water-wave.index.json",minBytes:1,maxBytes:65536),
        .init(name:"water-wave.rgba16f",minBytes:699048,maxBytes:699048),
        .init(name:"steam.index.json",minBytes:1,maxBytes:65536),
        .init(name:"steam.rgba",minBytes:349524,maxBytes:349524),
        .init(name:"steam-particles.bin",minBytes:24192,maxBytes:24192)
    ]
    static func issue(size:(String)->Int?)->String?{
        for rule in rules{
            guard let n=size(rule.name),n>=rule.minBytes,n<=rule.maxBytes else{
                return "V13 offline asset missing or invalid size: "+rule.name
            }
        }
        return nil
    }
    static func issue(directory:URL)->String?{
        issue{ name in
            guard let values=try? directory.appendingPathComponent(name).resourceValues(forKeys:[.isRegularFileKey,.fileSizeKey]),
                  values.isRegularFile==true else{return nil}
            return values.fileSize
        }
    }
}
