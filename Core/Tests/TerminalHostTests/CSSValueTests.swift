import Basics
import XCTest
@testable import TerminalHost

/// 期望值都是在原版的页面里量的
final class CSSValueTests: XCTestCase {
    // MARK: 长度

    func testLengths() {
        let contexts = Fixtures.css.contexts.map(CSSLengthContext.init)
        let boxWidth = 333.0 * 2, boxHeight = LayoutUnit(41.3 * 2).double
        compare(Fixtures.css.lengths) { row in
            // 宽度落到排版上时截断到 1/64 设备像素，位移不截断
            let width = CSSLength.parse(row.text).map { length in
                contexts.map { LayoutUnit(length.devicePixels(in: $0, percentBase: boxWidth)).double / 2 }
            }
            let offset = CSSLength.parse(row.text, allowsNegative: true).map { length in
                contexts.map { length.devicePixels(in: $0, percentBase: boxHeight) / 2 }
            }
            guard !isClose(width, row.width) || !isClose(offset, row.offset) else { return nil }
            return "\(row.text.debugDescription) → 宽 \(describe(width)) 位移 \(describe(offset))，应为 \(describe(row.width)) \(describe(row.offset))"
        }
    }

    func testLineHeights() {
        let contexts = Fixtures.css.contexts.map(CSSLengthContext.init)
        compare(Fixtures.css.lineHeights) { row in
            let height = CSSLineHeight.parse(row.text).map { value in contexts.map { value.devicePixels(in: $0).double / 2 } }
            return height == row.height ? nil : "\(row.text.debugDescription) → \(describe(height))，应为 \(describe(row.height))"
        }
    }

    /// 原版给的数只有六位有效数字
    private func isClose(_ a: [Double]?, _ b: [Double]?) -> Bool {
        guard let a, let b else { return a == nil && b == nil }
        return zip(a, b).allSatisfy { abs($0 - $1) <= 1e-5 * max(1, abs($0), abs($1)) }
    }

    private func describe<T>(_ value: T?) -> String { value.map { "\($0)" } ?? "不合法" }

    // MARK: 字体族

    func testFontFamilies() {
        compare(Fixtures.css.families) { row in
            CSSFontFamily.isValid(row.text) == row.isValid ? nil : "\(row.text.debugDescription) 应为\(row.isValid ? "合法" : "不合法")"
        }
    }

    // MARK: 颜色

    /// 合不合法，以及 getComputedStyle 的写法里那几个整数（OSC 10 / 11 的应答从这里来）
    func testComputedColors() {
        compare(Fixtures.css.colors) { row in
            let color = CSSColor.parse(row.text)?.resolved(current: .black)
            guard (color != nil) == (row.computed != nil) else { return "\(row.text.debugDescription) 应为\(row.computed == nil ? "不合法" : "合法")" }
            guard let color, let computed = row.computed else { return nil }
            let expected = legacyComponents(computed)
            let actual = color.serializedRGB.map { [Double($0.x), Double($0.y), Double($0.z), Double(color.alpha)] }
            guard let expected, let actual else { return (expected == nil) == (actual == nil) ? nil : "\(row.text) → \(describe(actual))，应为 \(computed)" }
            // 不透明度在写出来的时候只留两三位小数
            return expected[..<3] == actual[..<3] && abs(expected[3] - actual[3]) < 0.0035 ? nil : "\(row.text) → \(actual)，应为 \(computed)"
        }
    }

    /// `rgb(r, g, b)` / `rgba(r, g, b, a)`；其余写法（`oklch(…)`、`color(…)`）为 nil
    private func legacyComponents(_ computed: String) -> [Double]? {
        guard computed.hasPrefix("rgb") else { return nil }
        let numbers = computed.split { "rgba(), ".contains($0) }.compactMap { Double($0) }
        return numbers.count == 3 ? numbers + [1] : numbers
    }

    /// 画在白底上的样子，和原版的截图比。半透明的叠加在哪一步取整两边不同，允许差 1 级
    func testPaintedColors() {
        compare(Fixtures.css.colors) { row in
            guard let painted = row.painted, let color = CSSColor.parse(row.text)?.resolved(current: .black).rgba else { return nil }
            let actual = [color.r, color.g, color.b].map { Int((Double($0) * color.a + 255 * (1 - color.a)).rounded()) }
            let tolerance = color.a == 1 ? 0 : 1
            return zip(actual, painted).allSatisfy { abs($0 - $1) <= tolerance } ? nil : "\(row.text) → \(actual)，应为 \(painted)"
        }
    }

    // MARK: 整套样式

    /// 从配置到最后落在元素上的样子，包括加减字号
    func testStyles() {
        let viewport = Fixtures.css.contexts[1]
        compare(Fixtures.css.styles) { row in
            var styles = ValidatedStyles(Settings(row.settings))
            var context = CSSLengthContext(devicePixelRatio: 2, viewportWidth: viewport.viewportWidth, viewportHeight: viewport.viewportHeight, fontSize: 0)
            /// 字号、光标的宽、高、纵向位移，CSS px
            func sizes() -> [Double] {
                context.fontSize = styles.fontSize(devicePixelRatio: 2) * 2
                let width = LayoutUnit(styles.cursorWidth.devicePixels(in: context, percentBase: 333 * 2)).double
                let height = LayoutUnit(styles.cursorHeight.devicePixels(in: context, percentBase: 217 * 2)).double
                return [context.fontSize, width, height, styles.cursorTranslateY.devicePixels(in: context, percentBase: height)].map { $0 / 2 }
            }
            var problems: [String] = []
            func check(_ name: String, _ isRight: Bool, _ actual: Any, _ expected: Any) {
                if !isRight { problems.append("\(name) \(actual)，应为 \(expected)") }
            }

            let expected = row.expected
            check("尺寸", isClose(sizes(), expected.sizes[0]), sizes(), expected.sizes[0])
            let lineHeight = styles.lineHeight.devicePixels(in: context).double / 2
            check("行高", lineHeight == expected.lineHeight, lineHeight, expected.lineHeight)
            // 写对了就照用，写错了才退回默认的
            let fontFamily = expected.fontFamily == row.settings.fontFamily ? expected.fontFamily : Fixtures.currentDefault(expected.fontFamily)
            check("字体", JSText.trim(styles.fontFamily) == fontFamily, styles.fontFamily, fontFamily)
            for (name, color, computed) in [("字色", styles.textColor, expected.textColor), ("底色", styles.backgroundColor, expected.backgroundColor),
                                            ("反显字色", styles.inverseTextColor, expected.inverseTextColor), ("反显底色", styles.inverseBackgroundColor, expected.inverseBackgroundColor),
                                            ("光标色", styles.cursorColor, expected.cursorColor)] {
                check(name, isClose(color, CSSColor.parse(computed)!.resolved(current: .black).rgba), color, computed)
            }
            check("OSC 10", styles.textColorSpec == expected.textColorSpec, styles.textColorSpec, expected.textColorSpec)
            check("OSC 11", styles.backgroundColorSpec == expected.backgroundColorSpec, styles.backgroundColorSpec, expected.backgroundColorSpec)
            for (step, size) in zip(row.zoomSteps, expected.sizes.dropFirst()) {
                styles.changeFontSize(by: step)
                check("缩放 \(step) 之后的尺寸", isClose(sizes(), size), sizes(), size)
            }
            return problems.isEmpty ? nil : "\(row.settings)\n  → \(problems.joined(separator: "；"))"
        }
    }

    /// getComputedStyle 的写法自己也取过整，再读回来最多差一级
    private func isClose(_ a: RGBA, _ b: RGBA) -> Bool {
        abs(Int(a.r) - Int(b.r)) <= 1 && abs(Int(a.g) - Int(b.g)) <= 1 && abs(Int(a.b) - Int(b.b)) <= 1 && abs(a.a - b.a) < 0.0035
    }
}

final class ValidatedStylesTests: XCTestCase {
    /// 合法与否只看 CSS 语法还不够：全局关键字和 var() 换不出具体的值，一律退回默认
    func testKeywordsAndVariablesFallBack() {
        let defaults = ValidatedStyles(Settings())
        for text in ["inherit", " Initial ", "unset", "revert", "revert-layer", "var(--x)", "VAR (--x)", "calc(1px + var(--x))", "rgb(var(--x))"] {
            var settings = Settings()
            settings.fontFamily = text
            settings.cursorWidth = text
            settings.cursorTranslateY = text
            settings.textColor = text
            settings.backgroundColor = text
            settings.cursorColor = text
            let styles = ValidatedStyles(settings)
            XCTAssertEqual(styles.fontFamily, defaults.fontFamily, text)
            XCTAssertEqual(styles.textColor, .black, text)
            XCTAssertEqual(styles.backgroundColor, .white, text)
            XCTAssertEqual(styles.cursorColor, RGBA(rgb: 0x444444), text)
            let context = CSSLengthContext(devicePixelRatio: 2, viewportWidth: 800, viewportHeight: 600, fontSize: 44)
            XCTAssertEqual(styles.cursorWidth.devicePixels(in: context, percentBase: 0), 20, text)
            XCTAssertEqual(styles.cursorTranslateY.devicePixels(in: context, percentBase: 0), -10, text)
        }
    }

    /// 层层嵌套的 color-mix() 最里面写错了，也要马上判出来，不能每深一层就多花一倍时间
    func testDeeplyNestedColorMix() {
        func color(_ innermost: String, depth: Int) -> RGBA {
            var settings = Settings()
            settings.textColor = String(repeating: "color-mix(in srgb, red, ", count: depth) + innermost + String(repeating: ")", count: depth)
            settings.cursorColor = String(repeating: "color-mix(in srgb, ", count: depth) + innermost + String(repeating: ", red)", count: depth)
            let styles = ValidatedStyles(settings)
            return innermost == "red" ? styles.cursorColor : styles.textColor
        }
        XCTAssertEqual(color("red", depth: 60), RGBA(rgb: 0xFF0000))
        XCTAssertEqual(color("nonsense", depth: 60), .black)
    }

    /// 引号里、字体名里的 var( 也算；`my-var(` 前面是连字符，照样算；`xvar(` 不算
    func testVariableDetectionIsTextual() {
        func family(_ text: String) -> String {
            var settings = Settings()
            settings.fontFamily = text
            return ValidatedStyles(settings).fontFamily
        }
        XCTAssertEqual(family("\"var(\""), Settings().fontFamily)
        XCTAssertEqual(family("\"my-var(\""), Settings().fontFamily)
        XCTAssertEqual(family("\"xvar(\""), "\"xvar(\"")
        XCTAssertEqual(family("\"var\""), "\"var\"")
    }

    /// 重新读配置时缩放还在；Cmd 0 才回到配置里的字号
    func testZoomSurvivesReload() {
        var styles = ValidatedStyles(Settings())
        styles.changeFontSize(by: 1)
        styles.changeFontSize(by: 1)
        XCTAssertEqual(styles.fontSize(devicePixelRatio: 2), 24)
        var settings = Settings()
        settings.fontSize = "30px"
        var reloaded = ValidatedStyles(settings, fontZoom: styles.fontZoom)
        XCTAssertEqual(reloaded.fontSize(devicePixelRatio: 2), 32)
        reloaded.changeFontSize(by: 0)
        XCTAssertEqual(reloaded.fontSize(devicePixelRatio: 2), 30)
        XCTAssertEqual(reloaded.fontZoom, 0)
    }

    /// 在原版里量的：99999px 的字号算出来是 5000px（10000 设备像素）
    func testHugeFontSizeIsLimited() {
        var settings = Settings()
        settings.fontSize = "99999px"
        XCTAssertEqual(ValidatedStyles(settings).fontSize(devicePixelRatio: 2), 5000)
    }

    /// 缩到下限以后，往回加一次就要立刻见效，不能先把多减的补回来
    func testZoomStopsAtMinimum() {
        var styles = ValidatedStyles(Settings())
        for _ in 0..<40 { styles.changeFontSize(by: -1) }
        XCTAssertEqual(styles.fontSize(devicePixelRatio: 2), 6)
        styles.changeFontSize(by: 1)
        XCTAssertEqual(styles.fontSize(devicePixelRatio: 2), 7)
    }
}

private extension CSSLengthContext {
    init(_ measured: CSSFixtures.Context) {
        self.init(devicePixelRatio: measured.devicePixelRatio, viewportWidth: measured.viewportWidth, viewportHeight: measured.viewportHeight, fontSize: measured.fontSize)
        xHeight = measured.xHeight
        zeroAdvance = measured.zeroAdvance
        ideographAdvance = measured.ideographAdvance
        capHeight = measured.capHeight
        lineHeight = measured.lineHeight
    }
}

private extension Settings {
    init(_ input: CSSFixtures.Style.Input) {
        self.init()
        fontFamily = input.fontFamily
        fontSize = input.fontSize
        lineHeight = input.lineHeight
        cursorWidth = input.cursorWidth
        cursorHeight = input.cursorHeight
        cursorTranslateY = input.cursorTranslateY
        textColor = input.textColor
        backgroundColor = input.backgroundColor
        cursorColor = input.cursorColor
    }
}
