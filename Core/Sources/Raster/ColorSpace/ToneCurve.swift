import Foundation

/// 色彩描述文件里一个通道的曲线：要么给了公式，要么是一张等距采样的表
enum ToneCurve {
    case formula(TransferFunction)
    case table([UInt16])

    func callAsFunction(_ x: Float) -> Float {
        switch self {
        case .formula(let function):
            return function(x)
        case .table(let entries):
            let position = max(0, min(x, 1)) * Float(entries.count - 1)
            let low = Int(position)
            let high = Int(Float(bitPattern: (position + 1).bitPattern - 1))
            let l = Float(entries[low]) * (1 / 65535)
            let h = Float(entries[high]) * (1 / 65535)
            return l + (h - l) * (position - Float(low))
        }
    }

    /// 过一遍曲线再用 inverse 换回来，最多差多少
    func roundTripError(_ inverse: TransferFunction) -> Float {
        var count = 256
        if case .table(let entries) = self { count = max(count, entries.count) }
        let step = 1 / Float(count - 1)
        var error: Float = 0
        for i in 0..<count {
            let x = Float(i) * step
            let difference = abs(x - inverse(self(x)))
            error = error > difference ? error : difference
        }
        return error
    }

    /// 能当绘制目标用的公式：表要先拟合成公式
    func fitted() -> TransferFunction? {
        switch self {
        case .formula(let function): return function.inverted() == nil ? nil : function
        case .table(let entries): return CurveFitting(curve: self, count: entries.count).fit()
        }
    }
}

/// 把一张采样表拟合成 TransferFunction，移植自 skcms_ApproximateCurve：
/// 先尽量多吃进开头的直线段，剩下的用高斯-牛顿法拟合反函数的指数段，两种容差里取误差小的。
private struct CurveFitting {
    let curve: ToneCurve
    let count: Int
    private let step: Float

    init(curve: ToneCurve, count: Int) {
        self.curve = curve
        self.count = count
        step = 1 / Float(count - 1)
    }

    func fit() -> TransferFunction? {
        var best: TransferFunction?
        var smallestError = Float.infinity
        for tolerance in [Float(1.5) / 65535, Float(1) / 512] {
            guard let candidate = fit(tolerance: tolerance), candidate.isValid, let inverse = candidate.inverted() else { continue }
            let error = curve.roundTripError(inverse)
            if smallestError > error {
                smallestError = error
                best = candidate
            }
        }
        return smallestError.isFinite ? best : nil
    }

    private func fit(tolerance: Float) -> TransferFunction? {
        let (linearCount, slope) = linearPrefix(tolerance: tolerance)
        var f = TransferFunction(g: 1, a: 0, b: 0, c: slope, d: Float(linearCount - 1) * step, e: 0, f: 0)
        if linearCount == count {
            return TransferFunction(g: 1, a: slope, b: 0, c: 0, d: 0, e: 0, f: 0)
        }
        if linearCount == count - 1 {
            let last = curve(Float(count - 1) * step), previous = curve(Float(count - 2) * step)
            f.a = (last - previous) / step
            f.b = previous - f.a * Float(count - 2) * step
            return f
        }
        // 从过中点的纯指数曲线开始猜
        let middle = Float((linearCount + count) / 2) / Float(count - 1)
        f.g = fastLog2(curve(middle)) / fastLog2(middle)
        f.a = 1
        f.e = f.c * f.d + f.f - fastPower(f.a * f.d + f.b, f.g)
        guard let inverse = f.inverted(), let fitted = fitExponential(from: inverse, skipping: linearCount) else { return nil }
        return fitted.inverted()
    }

    /// 开头有多少个点落在同一条过原点的直线上（误差不超过 tolerance），以及它的斜率
    private func linearPrefix(tolerance: Float) -> (count: Int, slope: Float) {
        var points = 1
        var slope: Float = 0
        var lowest = -Float.infinity, highest = Float.infinity
        for i in 1..<count {
            let x = Float(i) * step
            let y = curve(x)
            let high = (y + tolerance) / x, low = (y - tolerance) / x
            if high < lowest || highest < low { break }
            highest = min(highest, high)
            lowest = max(lowest, low)
            let current = y / x
            if lowest <= current, current <= highest {
                points = i + 1
                slope = current
            }
        }
        return (points, slope)
    }

    private func fitExponential(from start: TransferFunction, skipping linearCount: Int) -> TransferFunction? {
        guard var current = joined(start) else { return nil }
        var best = current
        var smallestError = Float.infinity
        let initial = checkedError(current)
        if initial < smallestError { smallestError = initial }
        for _ in 0..<8 {
            guard let next = gaussNewtonStep(current, from: Float(linearCount) * step, points: count - linearCount), let fixed = joined(next) else { break }
            current = fixed
            let error = checkedError(current)
            if error < smallestError {
                smallestError = error
                best = current
            }
        }
        return smallestError.isFinite ? best : nil
    }

    /// 调整 b、e，让两段在 d 处接上
    private func joined(_ function: TransferFunction) -> TransferFunction? {
        var f = function
        if f.a < 0 { return nil }
        if f.a * f.d + f.b < 0 { f.b = -f.a * f.d }
        f.e = f.c * f.d + f.f - fastPower(f.a * f.d + f.b, f.g)
        return f.e.isFinite ? f : nil
    }

    private func checkedError(_ inverse: TransferFunction) -> Float {
        guard let function = inverse.inverted(), function.isValid, let again = function.inverted() else { return .infinity }
        return curve.roundTripError(again)
    }

    private func gaussNewtonStep(_ function: TransferFunction, from start: Float, points: Int) -> TransferFunction? {
        var matrix = Matrix3(rows: ([0, 0, 0], [0, 0, 0], [0, 0, 0]))
        var vector = SIMD3<Float>()
        for i in 0..<points {
            let (residual, gradient) = residual(at: start + Float(i) * step, function)
            matrix.rows.0 += gradient.x * gradient
            matrix.rows.1 += gradient.y * gradient
            matrix.rows.2 += gradient.z * gradient
            vector += gradient * residual
        }
        // 用不上的参数会让矩阵不可逆，把那一行一列换成单位阵
        for k in 0..<3 where matrix.isZero(rowAndColumn: k) { matrix[k, k] = 1 }
        guard let inverse = matrix.inverted() else { return nil }
        let change = inverse.applied(to: vector)
        var next = function
        next.g += change.x
        next.a += change.y
        next.b += change.z
        return next.g.isFinite && next.a.isFinite && next.b.isFinite ? next : nil
    }

    private func residual(at x: Float, _ f: TransferFunction) -> (Float, SIMD3<Float>) {
        let y = curve(x)
        let Y = max(f.a * y + f.b, 0), D = f.a * f.d + f.b
        let gradient = SIMD3<Float>(fastLog(Y) * fastPower(Y, f.g) - fastLog(D) * fastPower(D, f.g),
                                    y * f.g * fastPower(Y, f.g - 1) - f.d * f.g * fastPower(D, f.g - 1),
                                    f.g * fastPower(Y, f.g - 1) - f.g * fastPower(D, f.g - 1))
        return (x - (fastPower(Y, f.g) - fastPower(D, f.g) + f.c * f.d + f.f), gradient)
    }
}
