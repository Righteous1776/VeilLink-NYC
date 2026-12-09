import Foundation

// Original generic game merchandise. Prices are fictional integer game credits,
// not real USD, real money, or a purchase of external goods.
enum V15RetailDepartment:String,Codable,CaseIterable,Identifiable {
    case drinks, bakery, groceries, household
    var id:String{rawValue}
    var title:String{
        switch self{
        case .drinks:return "Drinks"
        case .bakery:return "Bakery"
        case .groceries:return "Groceries"
        case .household:return "Household"
        }
    }
    var chinese:String{
        switch self{
        case .drinks:return "饮料"
        case .bakery:return "烘焙"
        case .groceries:return "食品"
        case .household:return "日用品"
        }
    }
    var color:UInt32{
        switch self{
        case .drinks:return 0x476F87
        case .bakery:return 0x9B7954
        case .groceries:return 0x637C55
        case .household:return 0x817899
        }
    }
}
enum V15RetailPackage:String,Codable,CaseIterable {
    case bottle,can,carton,bag,box,jar,roll
    var width:Double{
        switch self{
        case .bottle:return 0.078
        case .can:return 0.074
        case .carton:return 0.095
        case .bag:return 0.14
        case .box:return 0.115
        case .jar:return 0.09
        case .roll:return 0.125
        }
    }
    var height:Double{
        switch self{
        case .bottle:return 0.23
        case .can:return 0.13
        case .carton:return 0.20
        case .bag:return 0.19
        case .box:return 0.16
        case .jar:return 0.125
        case .roll:return 0.14
        }
    }
    var depth:Double{
        switch self{
        case .bag:return 0.07
        case .carton,.box:return 0.075
        default:return width
        }
    }
}
struct V15RetailProduct:Equatable,Identifiable {
    let id:String
    let title:String
    let chinese:String
    let department:V15RetailDepartment
    let package:V15RetailPackage
    let price:Int
    let stock:Int
    let maxOwned:Int
    let color:UInt32
    let label:UInt32
    let unit:String
    let chineseUnit:String
    var valid:Bool{
        V15RetailID.valid(id) &&
        !title.isEmpty && title.utf8.count<=64 &&
        !chinese.isEmpty && chinese.utf8.count<=80 &&
        (1...100).contains(price) && (1...99).contains(stock) &&
        (1...30).contains(maxOwned) && color<=0xffffff && label<=0xffffff &&
        !unit.isEmpty && unit.utf8.count<=24 &&
        !chineseUnit.isEmpty && chineseUnit.utf8.count<=24
    }
    var icon:String{
        switch package{
        case .bottle:return "waterbottle"
        case .can:return "cylinder"
        case .carton:return "shippingbox"
        case .bag:return "bag"
        case .box:return "shippingbox"
        case .jar:return "cylinder"
        case .roll:return "circle"
        }
    }
}
enum V15RetailID{
    static func valid(_ s:String)->Bool{
        !s.isEmpty && s.utf8.count<=64 &&
        s.utf8.allSatisfy{(48...57).contains($0)||(97...122).contains($0)||$0==45}
    }
}
enum V15RetailError:Error,Equatable{
    case catalog,layout,unavailable,stale,capacity,stock,credits,invalid,protectedSave
}
struct V15RetailCatalog {
    let products:[V15RetailProduct]
    private let byID:[String:V15RetailProduct]
    init(_ products:[V15RetailProduct])throws{
        guard (1...64).contains(products.count),
              products.allSatisfy({$0.valid}),
              Set(products.map{$0.id}).count==products.count else{
            throw V15RetailError.catalog
        }
        for department in V15RetailDepartment.allCases{
            guard (1...12).contains(products.filter{$0.department==department}.count) else{
                throw V15RetailError.catalog
            }
        }
        self.products=products
        byID=Dictionary(uniqueKeysWithValues:products.map{($0.id,$0)})
    }
    func product(_ id:String)->V15RetailProduct?{byID[id]}
    func products(in department:V15RetailDepartment)->[V15RetailProduct]{
        products.filter{$0.department==department}
    }
    static func standard()throws->Self{
        func p(_ id:String,_ title:String,_ zh:String,_ department:V15RetailDepartment,
               _ package:V15RetailPackage,_ price:Int,_ stock:Int,_ maxOwned:Int,
               _ color:UInt32,_ label:UInt32,_ unit:String,_ zhUnit:String)->V15RetailProduct{
            .init(id:id,title:title,chinese:zh,department:department,package:package,
                  price:price,stock:stock,maxOwned:maxOwned,color:color,label:label,
                  unit:unit,chineseUnit:zhUnit)
        }
        return try .init([
            p("water","Still water","矿泉水",.drinks,.bottle,2,30,12,0xADC9D1,0x3F78A1,"500 mL","500 毫升"),
            p("sparkling","Sparkling water","气泡水",.drinks,.can,3,24,12,0xC5D8C5,0x438B8B,"330 mL","330 毫升"),
            p("orange","Orange juice","橙汁",.drinks,.carton,4,20,10,0xD99B48,0xF1E5C6,"250 mL","250 毫升"),
            p("tea","Tea drink","茶饮",.drinks,.bottle,3,20,10,0xA38252,0x607C53,"500 mL","500 毫升"),
            p("bread","Sliced bread","切片面包",.bakery,.bag,5,16,8,0xC7A56E,0xEEE3CC,"1 pack","1 袋"),
            p("rolls","Bread rolls","小餐包",.bakery,.bag,5,16,8,0xB88B56,0xDAD7BC,"1 pack","1 袋"),
            p("crackers","Crackers","饼干",.bakery,.box,4,20,10,0xC5AA73,0x884C3A,"1 box","1 盒"),
            p("oats","Oats","燕麦",.bakery,.carton,6,18,8,0xCDC2A5,0x7D8C61,"1 carton","1 盒"),
            p("rice","Rice","大米",.groceries,.bag,7,16,6,0xDFD9C9,0x678397,"1 bag","1 袋"),
            p("pasta","Pasta","意大利面",.groceries,.box,6,18,8,0xD1B66D,0x486C88,"1 box","1 盒"),
            p("jam","Fruit spread","果酱",.groceries,.jar,5,12,6,0x91604F,0xE1C9A0,"1 jar","1 罐"),
            p("cereal","Cereal","谷物早餐",.groceries,.box,7,16,6,0xD4C38B,0x728B9D,"1 box","1 盒"),
            p("tissue","Paper tissues","纸巾",.household,.box,3,20,10,0xCFD4D1,0x8C9BB5,"1 box","1 盒"),
            p("soap","Soap","香皂",.household,.box,4,18,10,0xC7D8C7,0x738D84,"1 bar","1 块"),
            p("notebook","Notebook","笔记本",.household,.box,5,16,8,0xA8B4C2,0xB4A387,"1 book","1 本"),
            p("paper","Paper roll","纸卷",.household,.roll,4,18,8,0xDFE0D9,0xB1B7C2,"1 roll","1 卷")
        ])
    }
}

/// Only display facings are passed to the renderer; the authoritative stock
/// remains in the player's atomic profile. Quantization prevents pointless
/// buffer rebuilds when a shelf still has the same visible occupancy.
struct V15RetailDisplayStock:Equatable{
    private let facings:[String:Int]
    init(rows:[(String,Int)]){
        var map=[String:Int]()
        for (id,count) in rows where V15RetailID.valid(id) && (0...99).contains(count){
            map[id]=min(2,count)
        }
        facings=map
    }
    func count(_ id:String)->Int{facings[id] ?? 0}
}
