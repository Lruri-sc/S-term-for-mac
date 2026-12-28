import AppKit
import XCTest
@_spi(Inspection) @testable import TerminalSurface

/// 整个画面和原版（chloe-term，Electron 44 / Chrome 152）的截图比。场景和截图在 TerminalSurfaceFixtures 里
final class PictureTests: XCTestCase {
    private struct Scene: Decodable {
        let name: String
        var scale: Double?
        var isActive: Bool?
        let steps: [Step]
    }

    private struct Step: Decodable {
        struct View: Decodable { let width: Double, height: Double }

        var write: String?
        var command: String?
        var type: String?
        var preedit: String?
        /// 行、行文本里第几个字，起点和终点
        var select: [Int]?
        var view: View?
        /// 这时候的画面应该和哪张图一样
        var picture: String?
    }

    private static let fixtures = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("../TerminalSurfaceFixtures").standardizedFileURL

    func testScenes() throws {
        // 里面的汉字是用方正喵呜画的
        try XCTSkipIf(NSFont(name: "FZMWK--GBK1-0", size: 12) == nil, "没装方正喵呜")
        let scenes = try JSONDecoder().decode([Scene].self, from: Data(contentsOf: Self.fixtures.appendingPathComponent("scenes.json")))
        for scene in scenes { try XCTContext.runActivity(named: scene.name) { _ in try play(scene) } }
    }

    private func play(_ scene: Scene) throws {
        let stage = Stage(scale: scene.scale ?? 2)
        stage.surface.setFocused(scene.isActive ?? true)
        for step in scene.steps {
            if let text = step.write { stage.write(text) }
            if let command = step.command { stage.perform(try XCTUnwrap(TerminalSurface.Command(rawValue: command))) }
            if let text = step.type { stage.type(text) }
            if let text = step.preedit { stage.compose(text) }
            if let ends = step.select {
                stage.inspector.select(from: (ends[0], ends[1]), to: (ends[2], ends[3]))
                stage.settle()
            }
            if let view = step.view { stage.resize(width: view.width, height: view.height, scale: scene.scale ?? 2) }
            if let picture = step.picture {
                try assertPicture(stage.canvas, matches: Self.fixtures.appendingPathComponent(picture + ".png"), tolerance: 20, picture)
                XCTAssertFalse(stage.hasStalePixels, "\(picture)：有地方该重画没重画")
            }
        }
    }
}
