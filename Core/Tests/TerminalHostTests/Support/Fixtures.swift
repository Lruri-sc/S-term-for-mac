import Foundation
@testable import TerminalHost

/// 原版算出来的期望值，在 ../TerminalHostFixtures 里，由那里的 generate.js 生成
enum Fixtures {
    static let css: CSSFixtures = load("css.json")
    static let node: NodeFixtures = load("node.json")

    /// 数据是按原版的默认字体量的，现在默认的是 Dudu Calligraphy：退回默认值的地方要换过来
    static func currentDefault(_ fontFamily: String) -> String {
        fontFamily == "\"Faraco Hand\", \"Sue Ellen Francisco\", sans-serif" ? Settings().fontFamily : fontFamily
    }

    private static func load<T: Decodable>(_ name: String) -> T {
        let tests = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let file = tests.appendingPathComponent("TerminalHostFixtures/\(name)")
        do {
            return try JSONDecoder().decode(T.self, from: Data(contentsOf: file))
        } catch {
            fatalError("读不了 \(file.path)：\(error)")
        }
    }
}

/// 在原版的页面里量的。单位是 CSS px，画面是 2 倍缩放
struct CSSFixtures: Decodable {
    /// 字体量是设备像素
    struct Context: Decodable {
        let viewportWidth, viewportHeight, devicePixelRatio: Double
        let fontSize, xHeight, zeroAdvance, ideographAdvance, capHeight, lineHeight: Double
    }

    /// 不合法的是 null，合法的每个 context 一个数
    struct Length: Decodable {
        let text: String
        let width: [Double]?
        let offset: [Double]?
    }

    struct LineHeight: Decodable {
        let text: String
        let height: [Double]?
    }

    struct Family: Decodable {
        let text: String
        let isValid: Bool
    }

    struct Color: Decodable {
        let text: String
        /// getComputedStyle 给出的写法
        let computed: String?
        /// 画在白底上，截图里的颜色
        let painted: [Int]?
    }

    struct Style: Decodable {
        struct Input: Decodable {
            let fontFamily, fontSize, lineHeight, cursorWidth, cursorHeight, cursorTranslateY, textColor, backgroundColor: String
            let cursorColor: String?
        }

        struct Expected: Decodable {
            let fontFamily: String
            let lineHeight: Double
            let textColor, backgroundColor, inverseTextColor, inverseBackgroundColor, cursorColor: String
            let textColorSpec, backgroundColorSpec: String
            /// 字号、光标的宽、高、纵向位移；第一组是没缩放时的，之后每缩放一次一组
            let sizes: [[Double]]
        }

        let settings: Input
        let zoomSteps: [Double]
        let expected: Expected
    }

    let contexts: [Context]
    let lengths: [Length]
    let lineHeights: [LineHeight]
    let families: [Family]
    let colors: [Color]
    let styles: [Style]
}

/// 在原版的主进程（node）里算的
struct NodeFixtures: Decodable {
    struct Number: Decodable {
        let text: String
        /// Double 的位模式，十六进制；NaN 写成 nan
        let bits: String
    }

    struct Text: Decodable {
        let text: String
        let result: String
    }

    struct JSON: Decodable {
        let text: String
        /// 语法错误的是 null
        let value: String?
    }

    struct Join: Decodable {
        let parts: [String]
        let result: String
    }

    struct FileURL: Decodable {
        let path: String
        let result: String
    }

    struct UTF8: Decodable {
        /// 十六进制
        let chunks: [String]
        /// 每块解出来的码点，最后多一组是流结束时补出来的
        let output: [[UInt32]]
    }

    struct Settings: Decodable {
        struct Result: Decodable, Equatable {
            var fontFamily, fontSize, lineHeight, cursorWidth, cursorHeight, cursorTranslateY, textColor, backgroundColor, backgroundImage: String
            var scrollback: Double
            var palette: [String]?
            var cursorColor: String?
        }

        /// 配置文件的内容
        let file: String
        let settings: Result
    }

    struct Environment: Decodable {
        let inherited: [[String]]
        let result: [[String]]
    }

    struct LastLogin: Decodable {
        let time: Double
        let timeZone: String
        let text: String
    }

    let parseFloat: [Number]
    let numberText: [Number]
    let trim: [Text]
    let json: [JSON]
    let join: [Join]
    let fileURL: [FileURL]
    let utf8: [UTF8]
    let settings: [Settings]
    let environment: [Environment]
    let lastLogin: [LastLogin]
}
