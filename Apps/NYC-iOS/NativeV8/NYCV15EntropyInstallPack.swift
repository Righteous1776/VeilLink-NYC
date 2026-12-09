import Foundation
#if canImport(CryptoKit)
import CryptoKit
#endif
#if canImport(NYCZlib)
import NYCZlib
#endif

/// Explicit bounded system-zlib entry point. An unavailable native module
/// fails closed rather than silently treating compressed bytes as raw.
enum V15EntropyInflate{
    enum Invalid:Error,Equatable{case unavailable,extent,stream}
    static let maximum=8*1024*1024
    static var available:Bool{
        #if canImport(NYCZlib)
        return true
        #else
        return false
        #endif
    }
    static func decode(_ input:Data,expected:Int)throws->Data{
        guard (1...maximum).contains(input.count),(1...maximum).contains(expected) else{throw Invalid.extent}
        #if canImport(NYCZlib)
        var output=Data(count:expected)
        let ok=input.withUnsafeBytes{(source:UnsafeRawBufferPointer) in
            output.withUnsafeMutableBytes{(target:UnsafeMutableRawBufferPointer) in
                nyc_storage_inflate_exact(source.bindMemory(to:UInt8.self).baseAddress,UInt32(input.count),
                    target.bindMemory(to:UInt8.self).baseAddress,UInt32(expected))
            }
        }
        guard ok==1 else{throw Invalid.stream}
        return output
        #else
        throw Invalid.unavailable
        #endif
    }
}

/// Random-access outer resource tree; three distinct digests authenticate
/// stored bytes, intermediate representation and exact original resource.
final class V15EntropyInstallPack{
    enum Invalid:Error,Equatable{case manifest,digest,identity,extent,path,mode}
    private struct Original:Decodable{
        struct Entry:Decodable{
            let path,category,sha256:String
            let bytes:Int
        }
        let schema,status,sourceCompleteSHA256,contactStorageMode:String
        let candidatePayloadBytes:Int
        let files:[Entry]
    }
    struct Entry:Decodable{
        let path,storage,category,mode,sourceSHA256,intermediateSHA256,sha256:String
        let sourceBytes,columnCandidateBytes,intermediateBytes,bytes:Int
        let candidateBytes:[String:Int]
    }
    private struct Manifest:Decodable{
        let schema,status,sourceInstallSHA256,sourceColumnSHA256,sourceCompleteSHA256,contactStorageMode:String
        let totals:[String:Int]
        let categoryBytes:[String:[String:Int]]
        let modeCounts:[String:Int]
        let maximumIntermediateBytes,maximumDecodedBytes:Int
        let files:[Entry]
    }
    static let sourceRevision=V15ColumnInstallPack.sourceRevision
    static let completeRevision=V15ColumnInstallPack.completeRevision
    static let limit=8*1024*1024
    static let modes=["raw","column","zlib-raw","zlib-column"]
    private let root:URL
    private let rows:[String:Entry]
    private let verify:(Data,String)->Bool
    let revision:String
    let sourceManifest:Data
    let entries:[Entry]
    let sourceBytes,columnBytes,storedBytes,maximumIntermediateBytes,maximumDecodedBytes:Int
    let sourceColumnRevision:String

    private static func checksum(_ data:Data,_ expected:String)->Bool{
        #if canImport(CryptoKit)
        return SHA256.hash(data:data).map{String(format:"%02x",$0)}.joined()==expected
        #else
        return false
        #endif
    }
    private static func read(_ url:URL,limit:Int)throws->Data{
        let r=try url.resourceValues(forKeys:[.fileSizeKey,.isRegularFileKey,.isSymbolicLinkKey])
        guard let n=r.fileSize,n>0,n<=limit,r.isRegularFile==true,r.isSymbolicLink==false else{throw Invalid.extent}
        let data=try Data(contentsOf:url)
        guard data.count==n else{throw Invalid.extent}
        return data
    }
    private static func suffix(_ mode:String)->String?{
        switch mode{
        case "raw":return ""
        case "column":return ".col"
        case "zlib-raw":return ".z"
        case "zlib-column":return ".col.z"
        default:return nil
        }
    }
    private static func checkEntry(_ r:Entry,old:Original.Entry)throws{
        guard let suffix=suffix(r.mode),r.storage==r.path+suffix,
              V15ColumnInstallPack.safePath(r.path),V15ColumnInstallPack.safePath(r.storage),
              r.sourceBytes==old.bytes,r.sourceSHA256==old.sha256,r.category==old.category,
              [r.sha256,r.sourceSHA256,r.intermediateSHA256].allSatisfy(V15ColumnInstallPack.validHash),
              (1...limit).contains(r.sourceBytes),(1...r.sourceBytes).contains(r.columnCandidateBytes),
              (1...r.sourceBytes).contains(r.intermediateBytes),
              (1...r.columnCandidateBytes).contains(r.bytes),
              r.candidateBytes["raw"]==r.sourceBytes,r.candidateBytes[r.mode]==r.bytes,
              r.candidateBytes.values.min()==r.bytes,r.candidateBytes["zlib-raw"] != nil,
              r.candidateBytes.allSatisfy({modes.contains($0.key) && (1...limit+65536).contains($0.value)}) else{throw Invalid.identity}
        let hasColumn=r.candidateBytes["column"] != nil
        if hasColumn{
            guard r.category=="compactRoad" || r.category=="compactFlat",
                  r.candidateBytes["column"]==r.columnCandidateBytes,
                  r.columnCandidateBytes<r.sourceBytes,r.candidateBytes["zlib-column"] != nil,
                  r.candidateBytes.count==4 else{throw Invalid.mode}
        }else{
            guard r.candidateBytes.count==2,r.columnCandidateBytes==r.sourceBytes else{throw Invalid.mode}
        }
        let column=r.mode=="column" || r.mode=="zlib-column"
        let zlib=r.mode=="zlib-raw" || r.mode=="zlib-column"
        if column{
            guard hasColumn,r.intermediateBytes==r.columnCandidateBytes else{throw Invalid.mode}
        }else{
            guard r.intermediateBytes==r.sourceBytes,r.intermediateSHA256==r.sourceSHA256 else{throw Invalid.mode}
        }
        if !zlib{
            guard r.bytes==r.intermediateBytes,r.sha256==r.intermediateSHA256 else{throw Invalid.mode}
        }
        // Check the deterministic minimum-size choice as well as its size.
        let best=modes.first(where:{r.candidateBytes[$0]==r.bytes})
        guard best==r.mode else{throw Invalid.mode}
    }
    init(root:URL,expectedRevision:String,expectedColumnRevision:String,
         verify:((Data,String)->Bool)?=nil)throws{
        let check=verify ?? Self.checksum
        guard V15ColumnInstallPack.validHash(expectedRevision),
              V15ColumnInstallPack.validHash(expectedColumnRevision) else{throw Invalid.digest}
        let source=try Self.read(root.appendingPathComponent("compact-install.json"),limit:Self.limit)
        let raw=try Self.read(root.appendingPathComponent("entropy-install.json"),limit:Self.limit)
        guard check(source,Self.sourceRevision),check(raw,expectedRevision) else{throw Invalid.digest}
        let p=try JSONDecoder().decode(Original.self,from:source)
        let m=try JSONDecoder().decode(Manifest.self,from:raw)
        guard p.schema=="nyc-v15-compact-install-candidate.v1",p.status=="candidate-not-active",
              p.sourceCompleteSHA256==Self.completeRevision,p.contactStorageMode=="derived-from-road",
              p.files.count==612,p.candidatePayloadBytes==160811005,
              m.schema=="nyc-v15-entropy-install.v1",m.status=="candidate-not-active",
              m.sourceCompleteSHA256==Self.completeRevision,m.sourceInstallSHA256==Self.sourceRevision,
              m.sourceColumnSHA256==expectedColumnRevision,m.contactStorageMode==p.contactStorageMode,
              m.files.count==p.files.count else{throw Invalid.manifest}
        var originals=[String:Original.Entry]()
        for r in p.files{
            guard originals.updateValue(r,forKey:r.path)==nil else{throw Invalid.identity}
        }
        var rows=[String:Entry](),names=Set<String>(),totals=[String:Int]()
        var categories=[String:[String:Int]](),modeCounts=[String:Int]()
        var maxIntermediate=0,maxDecoded=0
        for r in m.files{
            guard let old=originals[r.path],rows[r.path]==nil,names.insert(r.storage).inserted else{throw Invalid.identity}
            try Self.checkEntry(r,old:old)
            rows[r.path]=r
            for (k,v) in [("sourceBytes",r.sourceBytes),("columnCandidateBytes",r.columnCandidateBytes),("bytes",r.bytes)]{
                totals[k,default:0]+=v
                categories[r.category,default:[:]][k,default:0]+=v
            }
            categories[r.category,default:[:]]["files",default:0]+=1
            modeCounts[r.mode,default:0]+=1
            maxIntermediate=max(maxIntermediate,r.intermediateBytes)
            maxDecoded=max(maxDecoded,r.sourceBytes)
        }
        totals["files"]=rows.count
        guard totals==m.totals,categories==m.categoryBytes,modeCounts==m.modeCounts,
              totals["sourceBytes"]==p.candidatePayloadBytes,totals["bytes"]!<totals["columnCandidateBytes"]!,
              totals["columnCandidateBytes"]!<=totals["sourceBytes"]!,
              maxIntermediate==m.maximumIntermediateBytes,maxDecoded==m.maximumDecodedBytes else{throw Invalid.manifest}
        self.root=root;self.rows=rows;self.verify=check;revision=expectedRevision
        sourceManifest=source;sourceColumnRevision=expectedColumnRevision
        entries=m.files.sorted{$0.path<$1.path}
        sourceBytes=totals["sourceBytes"]!;columnBytes=totals["columnCandidateBytes"]!;storedBytes=totals["bytes"]!
        maximumIntermediateBytes=maxIntermediate;maximumDecodedBytes=maxDecoded
    }
    func read(_ path:String)throws->Data{
        guard let r=rows[path] else{throw Invalid.path}
        let stored=try Self.read(root.appendingPathComponent(r.storage),limit:r.bytes)
        guard stored.count==r.bytes,verify(stored,r.sha256) else{throw Invalid.digest}
        let intermediate:Data
        if r.mode.hasPrefix("zlib-"){
            intermediate=try V15EntropyInflate.decode(stored,expected:r.intermediateBytes)
        }else{intermediate=stored}
        guard intermediate.count==r.intermediateBytes,verify(intermediate,r.intermediateSHA256) else{throw Invalid.digest}
        let source=r.mode.hasSuffix("column") ? try V15ColumnStorageCodec.decode(intermediate):intermediate
        guard source.count==r.sourceBytes,verify(source,r.sourceSHA256) else{throw Invalid.digest}
        return source
    }
}
