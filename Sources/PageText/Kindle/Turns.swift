/// Noticing that the page was turned, from the pictures alone.

/// A small gray copy of a picture. The picture itself need not be kept to compare with.
public struct Sketch: Sendable {
    // Enough to tell pages apart, and quick to compare twice a second.
    static let columns = 256, rows = 160
    let spots: [UInt8]

    /// From pixels of four bytes, blue, green, red and one unused, in rows of `stride` bytes.
    public init(_ pixels: UnsafeRawBufferPointer, width: Int, height: Int, stride: Int) {
        var spots: [UInt8] = []
        spots.reserveCapacity(Self.columns * Self.rows)
        for row in 0..<Self.rows {
            let lines = row * height / Self.rows..<(row + 1) * height / Self.rows
            for column in 0..<Self.columns {
                let across = column * width / Self.columns..<(column + 1) * width / Self.columns
                var sum = 0
                for y in lines {
                    for x in across {
                        let at = y * stride + x * 4
                        sum += Int(pixels[at]) + Int(pixels[at + 1]) + Int(pixels[at + 2])
                    }
                }
                spots.append(UInt8(sum / max(1, lines.count * across.count * 3)))
            }
        }
        self.spots = spots
    }

    /// From 24 of 255 brighter or darker, a spot counts as changed, and from ten changed spots of a
    /// thousand, the picture does. Turning a page changed 165 to 296 of a thousand; a page left
    /// alone at most 9 (measured).
    func differs(from other: Sketch) -> Bool {
        let changed = zip(spots, other.spots).reduce(0) { $0 + (abs(Int($1.0) - Int($1.1)) > 24 ? 1 : 0) }
        return changed * 1000 >= 10 * spots.count
    }
}

/// Follows the pictures as they come.
public struct Turns: Sendable {
    private var last: Sketch?
    private var isMoving = false
    public init() {}

    /// Takes the next picture (`nil`: word that nothing changed). `true` once a changed picture has
    /// come to rest, so a page is not read in the middle of being turned.
    public mutating func next(_ picture: Sketch?) -> Bool {
        if let picture {
            let changed = last.map(picture.differs) ?? false
            last = picture
            if changed {
                isMoving = true
                return false
            }
        }
        defer { isMoving = false }
        return isMoving
    }
}
