import Basics
import Raster

/// 整形结果变成能直接画的字形
extension ShapedText {
    /// 每个字形在画布上的位置都摆好了，画的时候原点传 0。x 是整段的左边缘。
    ///
    /// 同一截里按 16.16 定点累加，每个位置、截与截之间换成单精度，最后才加上 x：原版如此，字形落在哪个 1/4 像素档上才会一致。
    /// text 给了的话跳过空格，它们没有墨迹
    func glyphRuns(x: LayoutUnit, in text: [UInt16]?) -> [GlyphRun] {
        glyphRuns(x: x) { text?[$0] != 0x20 }
    }

    /// 只要 includes 点了头的字形（参数是它对应的字符下标），位置和整段一起画时一样
    func glyphRuns(x: LayoutUnit, where includes: (Int) -> Bool) -> [GlyphRun] {
        let origin = Float(x.double)
        var out: [GlyphRun] = []
        out.reserveCapacity(runs.count)
        var start: Float = 0
        for run in runs {
            let storage = run.storage
            var pen = Int64((start * 65536).rounded())
            var glyphs: [GlyphRun.Glyph] = []
            glyphs.reserveCapacity(run.glyphs.count)
            for i in run.glyphs {
                if includes(Int(storage.characters[i])) {
                    let offset = storage.offsets.isEmpty ? .zero : storage.offsets[i]
                    glyphs.append(GlyphRun.Glyph(storage.ids[i], x: Double(origin + (Float(pen) / 65536 + Float(offset.dx))), y: Double(offset.dy)))
                }
                pen += Int64(storage.advances[i])
            }
            start = Float(pen) / 65536
            if !glyphs.isEmpty { out.append(GlyphRun(face: run.face, glyphs: glyphs)) }
        }
        return out
    }
}
