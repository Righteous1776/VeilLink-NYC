import Foundation
#if canImport(CryptoKit)
import CryptoKit
#endif

/// Virtual tree for exact outer storage. Existing resource paths remain
/// the identity; a compressed path cannot silently replace another file.
/// Reads are lazy and authenticate both the stored and reconstructed data.
final class V15ColumnInstallPack{
    enum Invalid:Error,Equatable{case digest,manifest,path,extent,identity}
    static let sourceRevision="be4536735c726fb35229d8d414e399330a88488406cbb456c70df149f85db96a"
    static let completeRevision="bb35e394a71106fbab149810c341e348379b21506b9f53230c355f8c8f5e763d"
    static let metadataLimit=8*1024*1024
    struct File:Decodable{
        let path,storage,category,mode,sourceSHA256,sha256:String
        let sourceBytes,bytes,sourceDeflateBytes,storedDeflateBytes:Int
        let blockModes:[String:Int]
    }
    private struct Source:Decodable{
        struct Entry:Decodable{
            let path,category,sha256:String
            let bytes:Int
        }
        let schema,status,sourceCompleteSHA256,contactStorageMode:String
        let candidatePayloadBytes:Int
        let categoryBytes:[String:Int]
        let files:[Entry]
    }
    private struct Manifest:Decodable{
        let schema,status,sourceInstallSHA256,sourceCompleteSHA256,contactStorageMode:String
        let maxDecodedFileBytes:Int
        let totals:[String:Int]
        let categoryBytes:[String:[String:Int]]
        let evaluatedBlockModes:[String:Int]
        let files:[File]
    }
    let revision:String
    let sourceManifest:Data
    let files:[File]
    let sourceBytes,storedBytes,sourceDeflateBytes,storedDeflateBytes:Int
    let maximumDecodedFileBytes:Int
    private let root:URL
    private let entries:[String:File]
    private let verify:(Data,String)->Bool
    static func validHash(_ value:String)->Bool{
        value.utf8.count==64 && value.utf8.allSatisfy{(48...57).contains($0)||(97...102).contains($0)}
    }
    static func safePath(_ s:String)->Bool{
        guard !s.isEmpty,s.utf8.count<=240,!s.hasPrefix("/"),!s.hasSuffix("/"),
              !s.contains("\\"),!s.contains("//"),!s.utf8.contains(0) else{return false}
        let parts=s.split(separator:"/",omittingEmptySubsequences:false)
        guard parts.allSatisfy({p in
            !p.isEmpty && p != "." && p != ".." &&
            p.utf8.allSatisfy{(48...57).contains($0)||(65...90).contains($0)||(97...122).contains($0)||[45,46,95].contains($0)}
        }) else{return false}
        return parts.first=="V15CompleteUrban" || parts.first=="V15CompactUrban"
    }
    private static func hash(_ data:Data,_ expected:String)->Bool{
        #if canImport(CryptoKit)
        return SHA256.hash(data:data).map{String(format:"%02x",$0)}.joined()==expected
        #else
        return false
        #endif
    }
    private static func read(_ url:URL,maximum:Int)throws->Data{
        let values=try url.resourceValues(forKeys:[.fileSizeKey,.isRegularFileKey,.isSymbolicLinkKey])
        guard let n=values.fileSize,n>0,n<=maximum,values.isRegularFile==true,
              values.isSymbolicLink==false else{throw Invalid.extent}
        let data=try Data(contentsOf:url)
        guard data.count==n else{throw Invalid.extent}
        return data
    }
    private static func expectedCategory(_ name:String,_ category:String)->Bool{
        switch category{
        case "sourceMetadata":
            return ["V15CompleteUrban/complete.json","V15CompleteUrban/Roads/indexed.json",
                "V15CompleteUrban/Roads/curve-roads.json","V15CompleteUrban/Roads/materials.json"].contains(name)
        case "compactRoad":
            return name.hasPrefix("V15CompactUrban/FaceRoads/") && name.hasSuffix(".fcr")
        case "compactFlat":
            return name.hasPrefix("V15CompactUrban/FlatLayers/") && name.hasSuffix(".flt")
        case "nativeObstacle":
            return name.hasPrefix("V15CompactUrban/Native/") && name.hasSuffix(".obs")
        case "budget":
            return ["V15CompactUrban/Budget/receipt.json","V15CompactUrban/Budget/receipt.sha256"].contains(name)
        case "compactMetadata":
            return ["V15CompactUrban/FaceRoads/materials.json","V15CompactUrban/FaceRoads/face-roads.json",
                    "V15CompactUrban/FlatLayers/flat-layers.json","V15CompactUrban/Native/obstacles.json"].contains(name)
        default:return false
        }
    }
    init(root:URL,expectedRevision:String,verify:((Data,String)->Bool)?=nil)throws{
        let check=verify ?? Self.hash
        guard Self.validHash(expectedRevision) else{throw Invalid.digest}
        let raw=try Self.read(root.appendingPathComponent("column-install.json"),maximum:Self.metadataLimit)
        let source=try Self.read(root.appendingPathComponent("compact-install.json"),maximum:Self.metadataLimit)
        guard check(raw,expectedRevision),check(source,Self.sourceRevision) else{throw Invalid.digest}
        let p=try JSONDecoder().decode(Source.self,from:source)
        let m=try JSONDecoder().decode(Manifest.self,from:raw)
        guard p.schema=="nyc-v15-compact-install-candidate.v1",p.status=="candidate-not-active",
              p.sourceCompleteSHA256==Self.completeRevision,p.contactStorageMode=="derived-from-road",
              p.files.count==612,p.candidatePayloadBytes==160811005,
              m.schema=="nyc-v15-column-install.v1",m.status=="candidate-not-active",
              m.sourceInstallSHA256==Self.sourceRevision,m.sourceCompleteSHA256==Self.completeRevision,
              m.contactStorageMode==p.contactStorageMode,m.files.count==p.files.count else{throw Invalid.manifest}
        var originals=[String:Source.Entry](),originalCategories=[String:Int]()
        for e in p.files{
            guard Self.safePath(e.path),Self.expectedCategory(e.path,e.category),Self.validHash(e.sha256),
                  e.bytes>0,e.bytes<=Self.metadataLimit,originals.updateValue(e,forKey:e.path)==nil else{throw Invalid.identity}
            originalCategories[e.category,default:0]+=e.bytes
        }
        guard originalCategories==p.categoryBytes,originalCategories.values.reduce(0,+)==p.candidatePayloadBytes else{throw Invalid.manifest}
        var entries=[String:File](),storageNames=Set<String>()
        var totals=[String:Int](),categories=[String:[String:Int]]()
        var blockTotals=[String:Int]()
        var rawFiles=0,columnFiles=0,maximum=0
        for e in m.files{
            guard let old=originals[e.path],entries[e.path]==nil,Self.safePath(e.storage),
                  storageNames.insert(e.storage).inserted,e.category==old.category,
                  e.sourceBytes==old.bytes,e.sourceSHA256==old.sha256,Self.validHash(e.sha256),
                  e.bytes>0,e.bytes<=e.sourceBytes,e.sourceDeflateBytes>0,
                  e.sourceDeflateBytes<=e.sourceBytes+65536,e.storedDeflateBytes>0,
                  e.storedDeflateBytes<=e.bytes+65536 else{throw Invalid.identity}
            if e.mode=="column"{
                guard ["compactRoad","compactFlat"].contains(e.category),e.storage==e.path+".col",
                      e.bytes<e.sourceBytes,e.bytes<=V15ColumnStorageCodec.maxFile,
                      e.sourceBytes<=V15ColumnStorageCodec.maxRaw,!e.blockModes.isEmpty,
                      e.blockModes.allSatisfy({["0","1","2","3","4","5","6"].contains($0.key) && (1...20000).contains($0.value)}) else{throw Invalid.manifest}
                columnFiles+=1
            }else{
                guard e.mode=="raw",e.storage==e.path,e.bytes==e.sourceBytes,e.sha256==e.sourceSHA256,
                      e.sourceDeflateBytes==e.storedDeflateBytes,e.blockModes.isEmpty else{throw Invalid.manifest}
                rawFiles+=1
            }
            let counts=["sourceBytes":e.sourceBytes,"bytes":e.bytes,
                "sourceDeflateBytes":e.sourceDeflateBytes,"storedDeflateBytes":e.storedDeflateBytes]
            for (k,v) in counts{
                totals[k,default:0]+=v
                categories[e.category,default:[:]][k,default:0]+=v
            }
            categories[e.category,default:[:]]["files",default:0]+=1
            categories[e.category,default:[:]]["columnFiles",default:0]+=(e.mode=="column" ? 1:0)
            for (k,v) in e.blockModes{blockTotals[k,default:0]+=v}
            maximum=max(maximum,e.sourceBytes)
            entries[e.path]=e
        }
        totals["files"]=entries.count;totals["rawFiles"]=rawFiles;totals["columnFiles"]=columnFiles
        guard columnFiles>0,rawFiles+columnFiles==612,totals==m.totals,categories==m.categoryBytes,
              categories["compactRoad"]?["files"]==359,categories["compactFlat"]?["files"]==162,
              totals["sourceBytes"]==p.candidatePayloadBytes,totals["bytes"]!<p.candidatePayloadBytes,
              maximum==m.maxDecodedFileBytes,
              m.evaluatedBlockModes.allSatisfy({["0","1","2","3","4","5","6"].contains($0.key) && (0...1_000_000).contains($0.value)}),
              blockTotals.allSatisfy({m.evaluatedBlockModes[$0.key,default:0]>=$0.value}) else{throw Invalid.manifest}
        self.root=root;revision=expectedRevision;sourceManifest=source;self.entries=entries;self.verify=check
        files=m.files.sorted{$0.path<$1.path}
        sourceBytes=totals["sourceBytes"]!;storedBytes=totals["bytes"]!
        sourceDeflateBytes=totals["sourceDeflateBytes"]!;storedDeflateBytes=totals["storedDeflateBytes"]!
        maximumDecodedFileBytes=maximum
    }
    func read(_ path:String)throws->Data{
        guard let entry=entries[path] else{throw Invalid.path}
        let stored=try Self.read(root.appendingPathComponent(entry.storage),maximum:entry.bytes)
        guard stored.count==entry.bytes,verify(stored,entry.sha256) else{throw Invalid.digest}
        let result=entry.mode=="column" ? try V15ColumnStorageCodec.decode(stored):stored
        guard result.count==entry.sourceBytes,verify(result,entry.sourceSHA256) else{throw Invalid.digest}
        return result
    }
}
