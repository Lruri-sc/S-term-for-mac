import XCTest

/// 一组组场景和原版逐字比对。输入在 ../TerminalEngineFixtures/scenarios.mjs
final class ScenarioTests: XCTestCase {
    func testWrapping() { check("折行") }
    func testCombiningCharacters() { check("组合字符") }
    func testReflow() { check("变宽变窄") }
    func testScrollRegion() { check("滚动区") }
    func testAlternateScreen() { check("备用屏") }
    func testErasing() { check("擦除") }
    func testStyles() { check("样式") }
    func testHyperlinks() { check("链接") }
    func testReports() { check("应答") }
    func testModesAndControls() { check("模式与控制字符") }
    func testScrollback() { check("历史") }
    func testReset() { check("复位") }
    func testMalformedSequences() { check("畸形序列") }
    func testCustomHandlers() { check("自定义处理函数") }
    /// 种子固定，拼法见 random.mjs
    func testRandomSequences() { check("随机序列") }

    /// 期望表里加了新的组，这里却没有对应的测试
    func testEveryGroupIsCovered() {
        XCTAssertEqual(checkedGroups, Set(Fixtures.shared.scenarios.keys))
    }

    private let checkedGroups: Set = [
        "折行", "组合字符", "变宽变窄", "滚动区", "备用屏", "擦除", "样式", "链接", "应答", "模式与控制字符", "历史", "复位", "畸形序列", "自定义处理函数",
        "随机序列"
    ]

    private func check(_ group: String, file: StaticString = #filePath, line: UInt = #line) {
        guard let scenarios = Fixtures.shared.scenarios[group], !scenarios.isEmpty else {
            XCTFail("期望表里没有「\(group)」", file: file, line: line)
            return
        }
        for scenario in scenarios {
            let title = "\(group)：\(scenario.name)"
            compare(scenario.run(.whole), scenario.snapshots, title, file: file, line: line)
            compare(scenario.run(.codePoints), scenario.snapshots, title + "（码点）", file: file, line: line)
            if scenario.flags.contains(.dependsOnChunks) { continue }
            // 切碎之后，按写入次数触发的事件自然不同。记了这些事件的场景就只比屏幕
            func comparable(_ snapshot: [String]) -> [String] {
                scenario.flags.contains(.events) ? snapshot.filter { !$0.hasPrefix("event ") } : snapshot
            }
            let expected = scenario.snapshots.map(comparable)
            compare(scenario.run(.unitByUnit).map(comparable), expected, title + "（逐个码元）", file: file, line: line)
            compare(scenario.run(.codePointByCodePoint).map(comparable), expected, title + "（逐个码点）", file: file, line: line)
        }
    }

    private func compare(_ actual: [[String]], _ expected: [[String]], _ title: String, file: StaticString, line: UInt) {
        for (index, (actual, expected)) in zip(actual, expected).enumerated() {
            let actualText = actual.joined(separator: "\n")
            let expectedText = expected.joined(separator: "\n")
            // String 的 == 会把组合字符和预组字符当成一样，这里要逐字节比
            if actualText.utf8.elementsEqual(expectedText.utf8) { continue }
            XCTFail("\(title)，第 \(index + 1) 张快照\n--- 原版\n\(expectedText)\n--- 实际\n\(actualText)", file: file, line: line)
        }
        XCTAssertEqual(actual.count, expected.count, title, file: file, line: line)
    }
}
