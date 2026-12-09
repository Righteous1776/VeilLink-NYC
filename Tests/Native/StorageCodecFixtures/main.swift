import Foundation
struct Fixture:Decodable{
    let name,kind,input:String
    let valid:Bool
    let expected:String?
    let extent:Int?
}
let args=CommandLine.arguments
guard args.count==2 else{fatalError("fixture directory")}
let root=URL(fileURLWithPath:args[1],isDirectory:true)
let fixtures=try JSONDecoder().decode([Fixture].self,from:Data(contentsOf:root.appendingPathComponent("fixtures.json")))
precondition(V15EntropyInflate.available)
var columnValid=0,columnInvalid=0,zlibValid=0,zlibInvalid=0
var names=Set<String>()
for f in fixtures{
    precondition(names.insert(f.name).inserted)
    let bytes=try Data(contentsOf:root.appendingPathComponent(f.input))
    do{
        let result:Data
        if f.kind=="column"{result=try V15ColumnStorageCodec.decode(bytes)}
        else{
            precondition(f.kind=="zlib")
            result=try V15EntropyInflate.decode(bytes,expected:f.extent!)
        }
        precondition(f.valid,"negative fixture accepted: \(f.name)")
        let expected=try Data(contentsOf:root.appendingPathComponent(f.expected!))
        precondition(result==expected,"different exact bits: \(f.name)")
        if f.kind=="column"{columnValid+=1}else{zlibValid+=1}
    }catch{
        precondition(!f.valid,"valid fixture rejected: \(f.name): \(error)")
        if f.kind=="column"{columnInvalid+=1}else{zlibInvalid+=1}
    }
}
precondition(columnValid==7 && columnInvalid==8 && zlibValid==1 && zlibInvalid==7)
print("V15 storage cross-language fixtures column modes=\(columnValid) rejected column=\(columnInvalid) exact zlib=\(zlibValid) rejected zlib=\(zlibInvalid) PASS")
