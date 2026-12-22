import Foundation

/// 用原版引擎算出来的期望值。输入在 ../TerminalEngineFixtures/scenarios.mjs，由同目录的 generate.mjs 生成。
struct Fixtures: Decodable {
    let scenarios: [String: [Scenario]]
    let tables: Tables

    static let shared: Fixtures = {
        let tests = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let file = tests.appendingPathComponent("TerminalEngineFixtures/expected.json")
        do {
            return try JSONDecoder().decode(Fixtures.self, from: Data(contentsOf: file))
        } catch {
            fatalError("读不了 \(file.path)：\(error)")
        }
    }()
}

/// 一串操作，和做到 snapshot 时屏幕该有的样子
struct Scenario: Decodable {
    let name: String
    let cols: Int
    let rows: Int
    let scrollback: Int
    let flags: Set<Flag>
    let steps: [Step]
    let snapshots: [[String]]

    enum Flag: String, Decodable {
        /// 全部事件都记进快照；否则只记应答、标题、响铃
        case events
        /// 装上几个自定义处理函数
        case hooks
        /// 收到标题时，在回调里把它写回终端
        case echoesTitle
        /// 结果取决于一次写进多少，不拿切碎的输入再跑
        case dependsOnChunks
    }

    /// 表里写成一段文字，或者 [种类, 数字…]
    enum Step: Decodable {
        case write(String)
        /// 直接给 UTF-16 单元，用来拆开代理对
        case units([UInt16])
        /// 重复很多遍，算一次写入
        case repeated(String, times: Int)
        case resize(cols: Int, rows: Int)
        case scrollback(Int)
        case scrollLines(Int)
        case disposeHook(Int)
        case clear
        case reset
        case snapshot

        init(from decoder: Decoder) throws {
            if let text = try? decoder.singleValueContainer().decode(String.self) {
                self = .write(text)
                return
            }
            var fields = try decoder.unkeyedContainer()
            let kind = try fields.decode(String.self)
            if kind == "repeated" {
                self = .repeated(try fields.decode(String.self), times: try fields.decode(Int.self))
                return
            }
            var numbers: [Int] = []
            while !fields.isAtEnd { numbers.append(try fields.decode(Int.self)) }
            switch (kind, numbers.count) {
            case ("units", _): self = .units(numbers.map { UInt16($0) })
            case ("resize", 2): self = .resize(cols: numbers[0], rows: numbers[1])
            case ("scrollback", 1): self = .scrollback(numbers[0])
            case ("scrollLines", 1): self = .scrollLines(numbers[0])
            case ("disposeHook", 1): self = .disposeHook(numbers[0])
            case ("clear", 0): self = .clear
            case ("reset", 0): self = .reset
            case ("snapshot", 0): self = .snapshot
            default: throw DecodingError.dataCorruptedError(in: fields, debugDescription: "不认识的步骤 \(kind) \(numbers)")
            }
        }
    }
}

struct Tables: Decodable {
    let widths: [String: String]
    let transitions: String
    let charsets: [String: String]
    let colors: [Color]
    let colorRequests: [ColorRequests]
    let payloadLimits: [PayloadLimit]
    let text: Text

    struct Color: Decodable {
        let spec: String
        let rgb: [Int]?
    }

    struct ColorRequests: Decodable {
        let input: String
        let events: [String]
    }

    struct PayloadLimit: Decodable {
        let introducer: String
        let length: Int
        /// 处理函数收到的长度，没调用是 nil
        let received: Int?
        /// 紧接着再来一条短的，收到的长度
        let next: Int?
    }

    struct Text: Decodable {
        let input: String
        let cols: Int
        let codes: [UInt32]
        /// "trimRight start end 十六进制的 UTF-16LE"
        let slices: [String]
    }

    /// 展开 "起点:值 起点:值 …"，每个值管到下一个起点为止
    static func expand(_ runs: String, count: Int) -> [UInt32] {
        let starts = runs.split(separator: " ").map { run -> (Int, UInt32) in
            let parts = run.split(separator: ":")
            return (Int(parts[0], radix: 16)!, UInt32(parts[1])!)
        }
        var values: [UInt32] = []
        values.reserveCapacity(count)
        for (index, (_, value)) in starts.enumerated() {
            let end = index + 1 < starts.count ? starts[index + 1].0 : count
            values.append(contentsOf: repeatElement(value, count: end - values.count))
        }
        return values
    }
}
