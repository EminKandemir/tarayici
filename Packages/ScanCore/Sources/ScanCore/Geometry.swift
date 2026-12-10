public func distanceMeters(_ a: SIMD3<Float>, _ b: SIMD3<Float>) -> Double {
    let dx = Double(a.x) - Double(b.x)
    let dy = Double(a.y) - Double(b.y)
    let dz = Double(a.z) - Double(b.z)
    return (dx * dx + dy * dy + dz * dz).squareRoot()
}

public func nearestVertex(to point: SIMD3<Float>, in positions: [SIMD3<Float>]) -> Int? {
    var best: Int?
    var bestDistance = Double.infinity
    for (index, position) in positions.enumerated() {
        let d = distanceMeters(point, position)
        if d < bestDistance {
            bestDistance = d
            best = index
        }
    }
    return best
}
