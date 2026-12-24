import XCTest
import PDFKit
import AVFoundation
@testable import KelimPDF

final class KelimPDFTests: XCTestCase {
    func testStoreRequirements() {
        let info = Bundle.main.infoDictionary ?? [:]
        XCTAssertFalse((info["CFBundleDisplayName"] as? String ?? "").isEmpty)
        // אפל דוחה העלאה בלי ארבעת הכיוונים
        XCTAssertEqual((info["UISupportedInterfaceOrientations"] as? [String])?.count, 4)
    }

    func testParsePages() {
        XCTAssertEqual(PDFEngine.parsePages("1-3, 5", count: 9), [0, 1, 2, 4])
        XCTAssertEqual(PDFEngine.parsePages("3-1", count: 9), [0, 1, 2])
        XCTAssertEqual(PDFEngine.parsePages("0, 10, abc, ", count: 9), [])
        XCTAssertEqual(PDFEngine.parsePages("8-12", count: 9), [7, 8])
        XCTAssertEqual(PDFEngine.parsePages("11-12", count: 9), [])
    }

    func testHugeRangeDoesNotHang() {
        let start = Date()
        XCTAssertEqual(PDFEngine.parsePages("1-9000000000", count: 2), [0, 1])
        XCTAssertLessThan(Date().timeIntervalSince(start), 1)
    }

    private func pages(_ n: Int) throws -> URL {
        let image = PDFEngine.textImage("Hello 123", size: 90, background: .white)
        return try PDFEngine.imagesToPDF(Array(repeating: image, count: n))
    }

    func testPDFOperations() throws {
        let three = try pages(3)
        XCTAssertEqual(try PDFEngine.open(three).pageCount, 3)
        XCTAssertEqual(try PDFEngine.open(PDFEngine.merge([three, three])).pageCount, 6)
        XCTAssertEqual(try PDFEngine.open(PDFEngine.extract(three, pages: [2, 0])).pageCount, 2)
        XCTAssertThrowsError(try PDFEngine.extract(three, pages: []))
        XCTAssertEqual(try PDFEngine.toImages(three).count, 3)
        XCTAssertLessThanOrEqual(byteCount(try PDFEngine.compress(three, target: 1_000_000)), 1_000_000)
        let stamp = Stamp(page: 1, image: PDFEngine.textImage("sig"), center: CGPoint(x: 0.5, y: 0.5), width: 0.3)
        XCTAssertEqual(try PDFEngine.open(PDFEngine.stamp(three, stamps: [stamp])).pageCount, 3)
        XCTAssertThrowsError(try PDFEngine.open(URL(fileURLWithPath: "/nope.pdf")))
    }

    func testDocx() throws {
        let file = try DocxEngine.write(pages: ["a < b & c", "שלום"])
        let data = try Data(contentsOf: file)
        XCTAssertNotNil(data.range(of: Data("a &lt; b &amp; c".utf8)))
        XCTAssertNotNil(data.range(of: Data("שלום".utf8)))
        XCTAssertThrowsError(try DocxEngine.write(pages: ["  ", "\n"]))
    }

    private func clip() async throws -> Clip {
        let url = try XCTUnwrap(Bundle(for: Self.self).url(forResource: "sample", withExtension: "mp4"))
        return try await Clip.load(url)
    }

    private func info(_ url: URL) async throws -> (seconds: Double, video: Int, audio: Int) {
        let asset = AVURLAsset(url: url)
        return (try await asset.load(.duration).seconds,
                try await asset.loadTracks(withMediaType: .video).count,
                try await asset.loadTracks(withMediaType: .audio).count)
    }

    func testVideoJoinSpeedAndText() async throws {
        let c = try await clip()
        var s = VideoSettings()
        s.speed = 2
        s.text = "שלום"
        s.aspect = .square
        let out = try await VideoEngine.export([c, c], s) { _ in }
        let i = try await info(out)
        XCTAssertEqual(i.seconds, c.duration, accuracy: 0.3)
        XCTAssertEqual(i.audio, 1)
    }

    func testVideoMuteAndAudioOnly() async throws {
        let c = try await clip()
        var s = VideoSettings()
        s.mute = true
        let muted = try await info(VideoEngine.export([c], s) { _ in })
        XCTAssertEqual(muted.audio, 0)
        s.audioOnly = true
        let sound = try await info(VideoEngine.export([c], s) { _ in })
        XCTAssertEqual(sound.video, 0)
        XCTAssertEqual(sound.audio, 1)
    }

    func testVideoSizeLimit() async throws {
        var s = VideoSettings()
        s.maxMB = 16
        let c = try await clip()
        let out = try await VideoEngine.export([c], s) { _ in }
        XCTAssertLessThan(byteCount(out), 16_000_000)
        XCTAssertGreaterThan(byteCount(out), 1000)
    }

    func testBrokenVideo() async {
        let url = outURL("x", "mp4")
        try? Data("no".utf8).write(to: url)
        do { _ = try await Clip.load(url); XCTFail("loaded junk") } catch {}
    }
}
