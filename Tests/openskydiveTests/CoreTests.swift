import AppKit
import XCTest

@testable import openskydive

final class CoreTests: XCTestCase {
    func testVoiceCorrections() {
        var t = Transcript()
        XCTAssertEqual(t.suffix(of: "向下滚动"), "向下滚动")
        t.commit()
        XCTAssertTrue(Transcript.stop(t.suffix(of: "向下滚动，停")))
        XCTAssertFalse(Transcript.stop("输入停止"))
        XCTAssertTrue(Transcript.stop("please stop"))
    }

    func testValidation() throws {
        let bad = [
            Step(action: .key, text: "shell"), Step(action: .open, text: "file:///tmp"),
            Step(action: .scroll, x: 0, y: 0, amount: Int.max), Step(action: .drag, x: 0, y: 0, toX: 100, toY: 25),
            Step(action: .click, x: -1, y: 13), Step(action: .type, text: "hello\nreturn"),
        ]
        for s in bad { XCTAssertThrowsError(try s.validated(width: 100, height: 100)) }
        var invalid = Engine()
        invalid.model = "invalid"
        XCTAssertThrowsError(
            try VisionModel(engine: invalid, apiKey: "fixture").request(jpeg: Data(), task: "test", history: []))
    }

    func testModels() throws {
        let config = Engine()
        let model = VisionModel(engine: config, apiKey: "fixture")
        let req = try model.request(jpeg: Data([1, 2]), task: "Describe", history: [])
        XCTAssertEqual(req.url?.absoluteString, "https://kaizo.top/v1/responses")
        XCTAssertEqual(req.value(forHTTPHeaderField: "Authorization"), "Bearer fixture")
        let payload = try XCTUnwrap(String(data: try XCTUnwrap(req.httpBody), encoding: .utf8))
        XCTAssertTrue(payload.contains("data:image/jpeg;base64,AQI="))
        XCTAssertTrue(payload.contains("gpt-6.2-sol"))
        XCTAssertFalse(payload.contains("fixture"))
        let response =
            #"{"output":[{"type":"message","content":[{"type":"output_text","text":"{\"action\":\"click\",\"x\":500,\"y\":250}"}]}]}"#
        let parsed = try VisionModel.parse(Data(response.utf8), width: 800, height: 400)
        XCTAssertEqual(parsed, [Step(action: .click, x: 400, y: 100)])
        let reply =
            #"{"output":[{"type":"message","content":[{"type":"output_text","text":"{\"action\":\"done\",\"text\":\"OK\"}"}]}]}"#
        XCTAssertEqual(try VisionModel.parse(Data(reply.utf8), width: 800, height: 400).first?.text, "OK")
        let batch =
            #"{"output":[{"type":"message","content":[{"type":"output_text","text":"{\"actions\":[{\"action\":\"open\",\"text\":\"Calculator\"},{\"action\":\"type\",\"text\":\"9+8\"},{\"action\":\"key\",\"text\":\"return\"}]}"}]}]}"#
        XCTAssertEqual(try VisionModel.parse(Data(batch.utf8), width: 800, height: 400).count, 3)
        XCTAssertThrowsError(
            try VisionModel.parse(
                Data(batch.replacingOccurrences(of: "type", with: "open").utf8), width: 800, height: 400))
        let malformed = response.replacingOccurrences(of: "500", with: "1001")
        XCTAssertThrowsError(try VisionModel.parse(Data(malformed.utf8), width: 800, height: 400))
    }

    private func example(dark: Bool = false) throws -> Frame {
        let bitmap = try XCTUnwrap(
            NSBitmapImageRep(
                bitmapDataPlanes: nil, pixelsWide: 800, pixelsHigh: 400, bitsPerSample: 8,
                samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0,
                bitsPerPixel: 0))
        NSGraphicsContext.saveGraphicsState()
        defer { NSGraphicsContext.restoreGraphicsState() }
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: bitmap)
        NSColor.white.setFill()
        NSRect(x: 0, y: 0, width: 800, height: 400).fill()
        (dark ? NSColor.white : NSColor.black).setFill()
        NSBezierPath(roundedRect: NSRect(x: 490, y: 100, width: 240, height: 100), xRadius: 20, yRadius: 20).fill()
        let attrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: 40, weight: .medium), .foregroundColor: NSColor.white,
        ]
        ("START" as NSString).draw(at: CGPoint(x: 546, y: 127), withAttributes: attrs)
        return Frame(image: try XCTUnwrap(bitmap.cgImage), display: CGRect(x: 0, y: 0, width: 1600, height: 800))
    }

    func testScreen() throws {
        let f = try example()
        XCTAssertEqual(f.position(610, 250), CGPoint(x: 1220, y: 500))
        XCTAssertTrue(f.matches(f, x: 550, y: 235))
        XCTAssertFalse(f.matches(try example(dark: true), x: 550, y: 235))
        XCTAssertLessThan(try f.jpeg().count, 50_000)
    }

}
