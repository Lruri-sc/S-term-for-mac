/// 3×3 矩阵，按行存。求逆用双精度算、存回单精度，和 skcms 的结果逐位一致。
struct Matrix3: Hashable {
    var rows: (SIMD3<Float>, SIMD3<Float>, SIMD3<Float>)

    static func == (a: Matrix3, b: Matrix3) -> Bool { a.rows == b.rows }

    func hash(into hasher: inout Hasher) {
        hasher.combine(rows.0)
        hasher.combine(rows.1)
        hasher.combine(rows.2)
    }

    subscript(row: Int, column: Int) -> Float {
        get { row == 0 ? rows.0[column] : row == 1 ? rows.1[column] : rows.2[column] }
        set {
            switch row {
            case 0: rows.0[column] = newValue
            case 1: rows.1[column] = newValue
            default: rows.2[column] = newValue
            }
        }
    }

    func isClose(to other: Matrix3) -> Bool {
        (0..<3).allSatisfy { r in (0..<3).allSatisfy { c in abs(self[r, c] - other[r, c]) < 0.01 } }
    }

    func isZero(rowAndColumn k: Int) -> Bool {
        (0..<3).allSatisfy { self[$0, k] == 0 && self[k, $0] == 0 }
    }

    func applied(to v: SIMD3<Float>) -> SIMD3<Float> {
        [rows.0.x * v.x + rows.0.y * v.y + rows.0.z * v.z,
         rows.1.x * v.x + rows.1.y * v.y + rows.1.z * v.z,
         rows.2.x * v.x + rows.2.y * v.y + rows.2.z * v.z]
    }

    static func * (a: Matrix3, b: Matrix3) -> Matrix3 {
        var product = a
        for r in 0..<3 {
            for c in 0..<3 { product[r, c] = a[r, 0] * b[0, c] + a[r, 1] * b[1, c] + a[r, 2] * b[2, c] }
        }
        return product
    }

    func inverted() -> Matrix3? {
        let m = { (r: Int, c: Int) in Double(self[r, c]) }
        var b0 = m(0, 0) * m(1, 1) - m(1, 0) * m(0, 1)
        var b1 = m(0, 0) * m(2, 1) - m(2, 0) * m(0, 1)
        var b2 = m(1, 0) * m(2, 1) - m(2, 0) * m(1, 1)
        var b3 = m(0, 2), b4 = m(1, 2), b5 = m(2, 2)
        let determinant = b0 * b5 - b1 * b4 + b2 * b3
        guard determinant != 0 else { return nil }
        let scale = 1 / determinant
        guard Float(scale).isFinite else { return nil }
        b0 *= scale; b1 *= scale; b2 *= scale; b3 *= scale; b4 *= scale; b5 *= scale
        let result = Matrix3(rows: (
            [Float(m(1, 1) * b5 - m(2, 1) * b4), Float(m(2, 1) * b3 - m(0, 1) * b5), Float(m(0, 1) * b4 - m(1, 1) * b3)],
            [Float(m(2, 0) * b4 - m(1, 0) * b5), Float(m(0, 0) * b5 - m(2, 0) * b3), Float(m(1, 0) * b3 - m(0, 0) * b4)],
            [Float(b2), Float(-b1), Float(b0)]))
        for r in 0..<3 { for c in 0..<3 where !result[r, c].isFinite { return nil } }
        return result
    }
}
