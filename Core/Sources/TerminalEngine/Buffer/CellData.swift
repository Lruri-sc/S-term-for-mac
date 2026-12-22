/// 用来填格子的一格内容（CellData）。
///
/// 原版的 CellData 还兼作"读出来的一格"，那部分由 `BufferLine` 的取值方法和 `CellAttributes` 代替，
/// 所以这里不带组合字符串：填充用的格子只会是空格子或 DECALN 的 E。
struct CellData {
    var content: UInt32 = NULL_CELL_CODE | NULL_CELL_WIDTH << Content.WIDTH_SHIFT
    var fg: UInt32 = 0
    var bg: UInt32 = 0
    var extended = ExtendedAttrs()
}
