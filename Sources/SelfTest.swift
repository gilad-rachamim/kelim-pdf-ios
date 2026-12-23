import AVFoundation
import PDFKit
import UIKit

/// בדיקה עצמית לסימולטור: מופעלת רק עם הארגומנט ‎-selftest
enum SelfTest {
    static var active: Bool { ProcessInfo.processInfo.arguments.contains("-selftest") }

    static func runIfAsked() {
        guard active else { return }
        setvbuf(stdout, nil, _IONBF, 0)
        Task { @MainActor in
            await run()
            print("SELFTEST DONE")
        }
    }

    @MainActor
    static func run() async {
        func check(_ name: String, _ work: () async throws -> Bool) async {
            do { print("SELFTEST \(try await work() ? "PASS" : "FAIL") \(name)") }
            catch { print("SELFTEST FAIL \(name): \(error.localizedDescription)") }
        }
        var pdf: URL!
        await check("images-to-pdf") {
            let img = PDFEngine.textImage("Hello 123", size: 90, background: .white)
            pdf = try PDFEngine.imagesToPDF([img, img, img])
            return try PDFEngine.open(pdf).pageCount == 3
        }
        await check("merge") { try PDFEngine.open(PDFEngine.merge([pdf, pdf])).pageCount == 6 }
        await check("split") { try PDFEngine.open(PDFEngine.extract(pdf, pages: PDFEngine.parsePages("1-2", count: 3))).pageCount == 2 }
        await check("compress") { byteCount(try PDFEngine.compress(pdf, target: 1_000_000)) <= 1_000_000 }
        await check("to-images") { try PDFEngine.toImages(pdf).count == 3 }
        await check("sign") {
            let stamp = Stamp(page: 0, image: PDFEngine.textImage("sig"), center: CGPoint(x: 0.5, y: 0.5), width: 0.3)
            return try PDFEngine.open(PDFEngine.stamp(pdf, stamps: [stamp])).pageCount == 3
        }
        var docx: URL!
        await check("pdf-to-word") {
            docx = try DocxEngine.write(pages: ["שלום עולם", "Second page"])
            return byteCount(docx) > 500
        }
        await check("word-to-pdf") { try PDFEngine.open(await WordConverter().convert(docx)).pageCount >= 1 }
        var clip: Clip!
        await check("make-video") {
            clip = try await Clip.load(try await sampleVideo())
            return clip.duration > 1.5
        }
        await check("video-join-rotate") {
            var s = VideoSettings()
            s.turns = 1
            s.speed = 2
            let out = try await VideoEngine.export([clip, clip], s) { _ in }
            return byteCount(out) > 0
        }
        await check("video-join-rotate-text") {
            var s = VideoSettings()
            s.turns = 1
            s.aspect = .square
            s.text = "שלום"
            s.speed = 2
            let out = try await VideoEngine.export([clip, clip], s) { _ in }
            let d = try await AVURLAsset(url: out).load(.duration).seconds
            return abs(d - clip.duration) < 0.3
        }
        await check("video-size-limit") {
            var s = VideoSettings()
            s.maxMB = 16
            return byteCount(try await VideoEngine.export([clip], s) { _ in }) < 16_000_000
        }
    }

    private static func sampleVideo() async throws -> URL {
        let url = outURL("sample", "mp4")
        let writer = try AVAssetWriter(outputURL: url, fileType: .mp4)
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: [
            AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: 640, AVVideoHeightKey: 360])
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
            kCVPixelBufferWidthKey as String: 640, kCVPixelBufferHeightKey as String: 360])
        writer.add(input)
        writer.startWriting()
        writer.startSession(atSourceTime: .zero)
        for frame in 0..<60 {
            while !input.isReadyForMoreMediaData { try await Task.sleep(nanoseconds: 10_000_000) }
            var buffer: CVPixelBuffer?
            CVPixelBufferCreate(nil, 640, 360, kCVPixelFormatType_32BGRA, nil, &buffer)
            guard let buffer else { throw AppError("no buffer") }
            CVPixelBufferLockBaseAddress(buffer, [])
            memset(CVPixelBufferGetBaseAddress(buffer), Int32(frame * 4), CVPixelBufferGetDataSize(buffer))
            CVPixelBufferUnlockBaseAddress(buffer, [])
            adaptor.append(buffer, withPresentationTime: CMTime(value: CMTimeValue(frame), timescale: 30))
        }
        input.markAsFinished()
        await writer.finishWriting()
        return url
    }
}
