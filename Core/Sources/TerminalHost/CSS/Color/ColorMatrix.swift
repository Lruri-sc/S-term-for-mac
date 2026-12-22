/// 颜色换算用的 3×3 矩阵，存三行
struct ColorMatrix {
    var x: SIMD3<Float>, y: SIMD3<Float>, z: SIMD3<Float>

    init(_ x: SIMD3<Float>, _ y: SIMD3<Float>, _ z: SIMD3<Float>) { (self.x, self.y, self.z) = (x, y, z) }

    func callAsFunction(_ v: SIMD3<Float>) -> SIMD3<Float> {
        SIMD3(ColorMatrix.dot(x, v), ColorMatrix.dot(y, v), ColorMatrix.dot(z, v))
    }

    var inverse: ColorMatrix {
        // 行列式要用双精度，单精度的误差会带到最后的颜色里
        let (x, y, z) = (SIMD3<Double>(x), SIMD3<Double>(y), SIMD3<Double>(z))
        let columns = [ColorMatrix.cross(y, z), ColorMatrix.cross(z, x), ColorMatrix.cross(x, y)]
        let determinant = (x * columns[0]).sum()
        func row(_ index: Int) -> SIMD3<Float> {
            SIMD3<Float>(SIMD3(columns[0][index], columns[1][index], columns[2][index]) / determinant)
        }
        return ColorMatrix(row(0), row(1), row(2))
    }

    private static func dot(_ a: SIMD3<Float>, _ b: SIMD3<Float>) -> Float { a.x * b.x + a.y * b.y + a.z * b.z }

    private static func cross(_ a: SIMD3<Double>, _ b: SIMD3<Double>) -> SIMD3<Double> {
        SIMD3(a.y * b.z - a.z * b.y, a.z * b.x - a.x * b.z, a.x * b.y - a.y * b.x)
    }
}
