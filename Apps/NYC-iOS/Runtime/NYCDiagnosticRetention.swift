import Foundation

/// Only operates on known debug diagnostic directories and known 64-byte
/// sample files. Never enumerate/delete checkpoint directories.
enum NYCDiagnosticRetention {
    static func prunePixels(folder:URL, keeping:Set<UUID>)throws {
        let fm=FileManager.default
        guard fm.fileExists(atPath:folder.path) else{return}
        for url in try fm.contentsOfDirectory(at:folder,includingPropertiesForKeys:[.isRegularFileKey,.isSymbolicLinkKey]){
            guard url.pathExtension=="rgba",let id=UUID(uuidString:url.deletingPathExtension().lastPathComponent),!keeping.contains(id) else{continue}
            let info=try url.resourceValues(forKeys:[.isRegularFileKey,.isSymbolicLinkKey])
            guard info.isRegularFile==true,info.isSymbolicLink != true else{continue}
            try fm.removeItem(at:url)
        }
    }
    static func pruneSessions(root:URL, preserving:UUID, limit:Int=5)throws {
        let fm=FileManager.default
        guard fm.fileExists(atPath:root.path) else{return}
        let keys:Set<URLResourceKey>=[.isDirectoryKey,.isSymbolicLinkKey,.contentModificationDateKey]
        var entries:[(URL,Date)]=[]
        for url in try fm.contentsOfDirectory(at:root,includingPropertiesForKeys:Array(keys)){
            guard let id=UUID(uuidString:url.lastPathComponent),id != preserving else{continue}
            let v=try url.resourceValues(forKeys:keys)
            guard v.isDirectory==true,v.isSymbolicLink != true else{continue}
            entries.append((url,v.contentModificationDate ?? .distantPast))
        }
        entries.sort{$0.1 == $1.1 ? $0.0.lastPathComponent<$1.0.lastPathComponent : $0.1>$1.1}
        for (url,_) in entries.dropFirst(max(0,limit-1)){try fm.removeItem(at:url)}
    }
    struct Export:Codable {
        let schema:Int
        let journal:Data
        let pixels:[String:Data]
        let missingPixels:[String]
        let scope:String
    }
    static func export(journal:Data,folder:URL,ids:Set<UUID>)throws->Data{
        guard journal.count<=2*1024*1024,ids.count<=1153 else{throw CocoaError(.fileReadCorruptFile)}
        var pixels:[String:Data]=[:],missing:[String]=[]
        for id in ids.sorted(by:{$0.uuidString<$1.uuidString}){
            let name=id.uuidString+".rgba",url=folder.appendingPathComponent(name)
            let v=try? url.resourceValues(forKeys:[.isRegularFileKey,.isSymbolicLinkKey,.fileSizeKey])
            if v?.isRegularFile==true,v?.isSymbolicLink != true,v?.fileSize==64,
               let bytes=try? Data(contentsOf:url),bytes.count==64{pixels[name]=bytes}
            else{missing.append(name)}
        }
        let encoder=JSONEncoder();encoder.outputFormatting=[.sortedKeys]
        return try encoder.encode(Export(schema:1,journal:journal,pixels:pixels,missingPixels:missing,
          scope:"native diagnostic ring and sampled pixel artifacts; no checkpoints or system GPU logs"))
    }
}
