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
        guard usableRoot(directory) else{return "Offline asset root missing or invalid"}
        return issue{ name in regularFileSize(directory.appendingPathComponent(name)) }
    }
    fileprivate static func usableRoot(_ url:URL)->Bool{
        guard url.isFileURL,
              let values=try? url.resourceValues(forKeys:[.isDirectoryKey,.isSymbolicLinkKey])
        else{return false}
        return values.isDirectory==true && values.isSymbolicLink==false
    }
    fileprivate static func regularFileSize(_ url:URL)->Int?{
        guard let values=try? url.resourceValues(forKeys:[.isRegularFileKey,.isSymbolicLinkKey,.fileSizeKey]),
              values.isRegularFile==true,values.isSymbolicLink==false else{return nil}
        return values.fileSize
    }
}


/// Cheap, common startup inventory. No file payload is decoded here.
/// Existing exact content/hash validation remains with the individual
/// resource owners; this gate only avoids needless compilation on failure.
enum V15StartupOfflineGate {
    static let worldFiles:[String] = {
        let stems=["world-lines","world-massing","world-static","world-scenery","world-boroughs","world-terrain","world-skyline","world-street"]
        return stems.flatMap{[$0+".index.json",$0+".bin"]}+["actors.index.json","sedan.bin","taxi.bin","suv.bin","bus.bin","bus-sign.rgba","person-mesh.bin","person-poses.bin","bike.bin","motorcycle.bin","rider-poses.bin","helicopter.bin","world-tree-sites.json","world-lamps.json","furniture.index.json","furniture-mesh.bin","furniture-poses.bin","trees.index.json","trees-mesh.bin","trees-atlas.bin","trees-placements.json"]
    }()
    static func issue(surveyOnly:Bool,size:(String)->Int?)->String?{
        if let issue=V13OfflineAssets.issue(size:size){return issue}
        guard !surveyOnly else{return nil}
        for name in worldFiles{
            guard let bytes=size(name),bytes>0 else{return "Required offline asset missing or empty: "+name}
        }
        return nil
    }
    static func issue(directory:URL,surveyOnly:Bool)->String?{
        guard V13OfflineAssets.usableRoot(directory) else{return "Offline asset root missing or invalid"}
        return issue(surveyOnly:surveyOnly){ name in
            V13OfflineAssets.regularFileSize(directory.appendingPathComponent(name))
        }
    }
}
