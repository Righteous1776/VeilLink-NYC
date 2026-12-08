import Foundation

/// Immutable tile of surveyed ground samples. Missing coverage is not sea level.
struct V15ElevationTile {
    enum Invalid: Error { case format }
    let cellX, cellZ, spacing, count: Int
    private let heights: [Int32]
    init(data: Data) throws {
        guard data.count >= 24, data.prefix(8) == Data("NYCELEV1".utf8) else { throw Invalid.format }
        func word(_ offset: Int) -> UInt32 {
            let i = data.startIndex + offset
            return UInt32(data[i]) | UInt32(data[i+1]) << 8 | UInt32(data[i+2]) << 16 | UInt32(data[i+3]) << 24
        }
        let x = Int(Int32(bitPattern: word(8))), z = Int(Int32(bitPattern: word(12)))
        let s = Int(word(16)), n = Int(word(20))
        guard (-10000...10000).contains(x), (-10000...10000).contains(z), [1,2,4,8,16].contains(s), n == 64/s+1, data.count == 24+n*n*4 else { throw Invalid.format }
        let h = (0..<(n*n)).map { Int32(bitPattern: word(24+$0*4)) }
        guard h.contains(where: { $0 != Int32.min }), h.allSatisfy({ $0 == Int32.min || (-1000000...1000000).contains($0) }) else { throw Invalid.format }
        cellX=x; cellZ=z; spacing=s; count=n; heights=h
    }
    /// Exact lattice node, with explicit missing coverage.
    func node(column:Int,row:Int)->Double? {
        guard (0..<count).contains(column),(0..<count).contains(row) else{return nil}
        let h=heights[row*count+column]
        return h == Int32.min ? nil:Double(h)/100
    }
    func height(x: Double, z: Double) -> Double? {
        let u=(x-Double(cellX*64))/Double(spacing), v=(z-Double(cellZ*64))/Double(spacing)
        guard u.isFinite, v.isFinite, u>=0, v>=0, u<=Double(count-1), v<=Double(count-1) else { return nil }
        let i=min(count-2,Int(floor(u))), j=min(count-2,Int(floor(v)))
        let a=u-Double(i), b=v-Double(j)
        let points=[(i+j*count,(1-a)*(1-b)),(i+1+j*count,a*(1-b)),(i+(j+1)*count,(1-a)*b),(i+1+(j+1)*count,a*b)]
        var sum=0.0
        for (index,weight) in points where weight>0 {
            let h=heights[index]; guard h != Int32.min else { return nil }
            sum += Double(h)*weight/100
        }
        return sum
    }
}
