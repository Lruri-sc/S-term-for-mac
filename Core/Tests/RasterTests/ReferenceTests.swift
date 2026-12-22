import CoreText
import XCTest
@testable import Raster

/// 和原版（chloe-term，Electron 44 / Chrome 152）的截图逐像素比，一个像素都不许差
final class ReferenceTests: XCTestCase {
    /// 正常、粗体、斜体、粗斜体
    func testStyles() throws { try check("styles") }

    /// 汉字的常规和粗体
    func testHan() throws { try check("han") }

    /// 亮底暗字、暗底亮字、彩色字
    func testColors() throws { try check("colors") }

    /// 一倍屏
    func testSmallColors() throws { try check("small") }

    /// 半透明组，带底色和不带底色
    func testDim() throws { try check("dim") }

    /// 五种下划线，碰到下伸的笔画断开
    func testUnderlines() throws { try check("underlines") }

    /// 删除线、上划线，几条线同时出现
    func testStrikes() throws { try check("strikes") }

    /// 线和字不同色，半透明组里的线
    func testLineColors() throws { try check("line-colors") }

    /// 画成图形的字符：方块、线框、斜线、盲文点
    func testShapes() throws { try check("shapes") }

    /// 一倍屏上格子的边常常落在半个像素处
    func testShapesAtSingleScale() throws { try check("shapes-1x") }

    /// 平铺的背景图上叠文字和半透明的底色
    func testPicture() throws { try check("picture") }

    /// 四条边上的延色
    func testEdgeStrips() throws { try check("edges") }

    /// 大到不走掩膜、直接画轮廓的字
    func testLargeGlyphs() throws { try check("large") }

    func testEmoji() throws { try check("emoji") }

    private func check(_ name: String, file: StaticString = #filePath, line: UInt = #line) throws {
        let scene = try ReferenceScene(name)
        if let recorded = scene.systemFont {
            let installed = CTFontCopyName(try ReferenceScene.font(recorded.name, size: 12), kCTFontVersionNameKey) as String?
            try XCTSkipIf(installed != recorded.version, "截图用的 \(recorded.name) 是 \(recorded.version)，这台机器上是 \(installed ?? "无")")
        }
        assertSamePixels(try scene.render(), try ReferenceScene.image(name), file: file, line: line)
    }
}
