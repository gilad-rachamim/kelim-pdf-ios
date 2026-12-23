import AVFoundation
import UIKit

struct Clip: Identifiable {
    let id = UUID()
    let url: URL
    let duration: Double
    var start: Double
    var end: Double

    static func load(_ url: URL) async throws -> Clip {
        let d = try await AVURLAsset(url: url).load(.duration).seconds
        guard d.isFinite, d > 0 else { throw AppError("לא הצלחתי לקרוא את הסרטון") }
        return Clip(url: url, duration: d, start: 0, end: d)
    }
}

enum Aspect: String, CaseIterable, Identifiable {
    case source = "מקור", status = "9:16 סטטוס", square = "1:1 ריבוע", wide = "16:9 רוחב"
    var id: String { rawValue }
    var ratio: CGFloat? {
        switch self {
        case .source: return nil
        case .status: return 9.0 / 16.0
        case .square: return 1
        case .wide: return 16.0 / 9.0
        }
    }
}

struct VideoSettings {
    var turns = 0
    var aspect = Aspect.source
    var fill = true
    var text = ""
    var textTop = false
    var speed = 1.0
    var mute = false
    var audioOnly = false
    var shortSide = 0       // 0 = כמו במקור
    var maxMB = 0           // 0 = בלי מגבלה
}

enum VideoEngine {
    static func export(_ clips: [Clip], _ s: VideoSettings, progress: @escaping @Sendable (Float) -> Void) async throws -> URL {
        var url = try await once(clips, s, progress: progress)
        if s.maxMB > 0 {
            var smaller = s
            for side in [480, 360, 240] where byteCount(url) > s.maxMB * 1_000_000 {
                smaller.shortSide = side
                url = try await once(clips, smaller, progress: progress)
            }
        }
        return url
    }

    private static func once(_ clips: [Clip], _ s: VideoSettings, progress: @escaping @Sendable (Float) -> Void) async throws -> URL {
        if clips.isEmpty { throw AppError("לא נבחר סרטון") }
        let comp = AVMutableComposition()
        guard let video = comp.addMutableTrack(withMediaType: .video, preferredTrackID: kCMPersistentTrackID_Invalid),
              let audio = comp.addMutableTrack(withMediaType: .audio, preferredTrackID: kCMPersistentTrackID_Invalid)
        else { throw AppError("לא הצלחתי להכין את הסרטון") }

        var cursor = CMTime.zero
        var parts: [(range: CMTimeRange, natural: CGSize, preferred: CGAffineTransform)] = []
        var hasAudio = false
        for clip in clips {
            let asset = AVURLAsset(url: clip.url)
            guard let v = try await asset.loadTracks(withMediaType: .video).first else {
                throw AppError("אחד הקבצים הוא לא סרטון")
            }
            let (natural, preferred, available) = try await v.load(.naturalSize, .preferredTransform, .timeRange)
            let range = CMTimeRange(start: CMTime(seconds: clip.start, preferredTimescale: 600),
                                    end: CMTime(seconds: clip.end, preferredTimescale: 600))
                .intersection(available)
            try video.insertTimeRange(range, of: v, at: cursor)
            if !s.mute || s.audioOnly, let a = try await asset.loadTracks(withMediaType: .audio).first {
                try audio.insertTimeRange(range, of: a, at: cursor)
                hasAudio = true
            }
            var length = range.duration
            if s.speed != 1 {
                length = CMTimeMultiplyByFloat64(range.duration, multiplier: 1 / s.speed)
                comp.scaleTimeRange(CMTimeRange(start: cursor, duration: range.duration), toDuration: length)
            }
            parts.append((CMTimeRange(start: cursor, duration: length), natural, preferred))
            cursor = cursor + length
        }
        if !hasAudio { comp.removeTrack(audio) }

        if s.audioOnly {
            if !hasAudio { throw AppError("לסרטון אין קול") }
            comp.removeTrack(video)
            return try await run(comp, preset: AVAssetExportPresetAppleM4A, type: .m4a, ext: "m4a",
                                 videoComposition: nil, limit: 0, progress: progress)
        }

        func turned(_ natural: CGSize, _ preferred: CGAffineTransform) -> (CGAffineTransform, CGSize) {
            func normalize(_ t: CGAffineTransform) -> (CGAffineTransform, CGSize) {
                let r = CGRect(origin: .zero, size: natural).applying(t)
                return (t.concatenating(CGAffineTransform(translationX: -r.minX, y: -r.minY)), r.size)
            }
            let (upright, _) = normalize(preferred)
            return normalize(upright.concatenating(CGAffineTransform(rotationAngle: CGFloat(s.turns % 4) * .pi / 2)))
        }

        let base = turned(parts[0].natural, parts[0].preferred).1
        let ratio = s.aspect.ratio ?? base.width / base.height
        var short = min(base.width, base.height)
        if s.shortSide > 0 { short = min(short, CGFloat(s.shortSide)) }
        func even(_ v: CGFloat) -> CGFloat { max(2, (v / 2).rounded() * 2) }
        let render = ratio >= 1 ? CGSize(width: even(short * ratio), height: even(short))
                                : CGSize(width: even(short), height: even(short / ratio))

        let instructions: [AVMutableVideoCompositionInstruction] = parts.map { part in
            let (t, size) = turned(part.natural, part.preferred)
            let kx = render.width / size.width, ky = render.height / size.height
            let k = s.fill && s.aspect != .source ? max(kx, ky) : min(kx, ky)
            let final = t.concatenating(CGAffineTransform(scaleX: k, y: k))
                .concatenating(CGAffineTransform(translationX: (render.width - size.width * k) / 2,
                                                 y: (render.height - size.height * k) / 2))
            let layer = AVMutableVideoCompositionLayerInstruction(assetTrack: video)
            layer.setTransform(final, at: part.range.start)
            let instruction = AVMutableVideoCompositionInstruction()
            instruction.timeRange = part.range
            instruction.layerInstructions = [layer]
            return instruction
        }
        let vc = AVMutableVideoComposition()
        vc.renderSize = render
        vc.frameDuration = CMTime(value: 1, timescale: 30)
        vc.instructions = instructions

        let text = s.text.trimmingCharacters(in: .whitespacesAndNewlines)
        let preset = s.shortSide > 0 && s.shortSide < 480 ? AVAssetExportPresetMediumQuality : AVAssetExportPresetHighestQuality
        let framed = try await run(comp, preset: preset, type: .mp4, ext: "mp4", videoComposition: vc,
                                   limit: text.isEmpty ? s.maxMB : 0, progress: progress)
        if text.isEmpty { return framed }

        // מעבר שני: הטקסט מונח על כל פריים
        let image = PDFEngine.textImage(text, size: max(14, short * 0.07), color: .white,
                                        background: UIColor.black.withAlphaComponent(0.6))
        guard let cg = image.cgImage else { throw AppError("לא הצלחתי ליצור את הטקסט") }
        let k = min(1, render.width * 0.92 / image.size.width)
        // ב-CoreImage ציר ה-y מתחיל מלמטה
        let y = s.textTop ? render.height - image.size.height * k - render.height * 0.06 : render.height * 0.06
        let overlay = CIImage(cgImage: cg)
            .transformed(by: CGAffineTransform(scaleX: k, y: k))
            .transformed(by: CGAffineTransform(translationX: (render.width - image.size.width * k) / 2, y: y))
        let source = AVURLAsset(url: framed)
        let captions = try await AVMutableVideoComposition.videoComposition(with: source) { request in
            request.finish(with: overlay.composited(over: request.sourceImage), context: nil)
        }
        return try await run(source, preset: preset, type: .mp4, ext: "mp4", videoComposition: captions,
                             limit: s.maxMB, progress: progress)
    }

    private static func run(_ asset: AVAsset, preset: String, type: AVFileType, ext: String,
                            videoComposition: AVVideoComposition?, limit: Int,
                            progress: @escaping @Sendable (Float) -> Void) async throws -> URL {
        guard let session = AVAssetExportSession(asset: asset, presetName: preset) else {
            throw AppError("הייצוא לא נתמך במכשיר")
        }
        let out = outURL(ext == "m4a" ? "קול" : "סרטון", ext)
        session.outputURL = out
        session.outputFileType = type
        session.videoComposition = videoComposition
        session.shouldOptimizeForNetworkUse = true
        if limit > 0 { session.fileLengthLimit = Int64(limit) * 1_000_000 }
        let ticker = Task {
            while !Task.isCancelled {
                progress(session.progress)
                try? await Task.sleep(nanoseconds: 300_000_000)
            }
        }
        await session.export()
        ticker.cancel()
        guard session.status == .completed else {
            throw AppError("הייצוא נכשל: \(session.error?.localizedDescription ?? "")")
        }
        return out
    }
}
