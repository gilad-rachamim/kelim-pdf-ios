import PDFKit
import UIKit
import Vision

struct AppError: LocalizedError {
    let message: String
    init(_ m: String) { message = m }
    var errorDescription: String? { message }
}

func outURL(_ name: String, _ ext: String) -> URL {
    var base = FileManager.default.temporaryDirectory.appendingPathComponent("out")
    #if DEBUG
    // בדיקות בלבד: תוצרים לתיקייה שהבדיקה קוראת
    if let path = ProcessInfo.processInfo.environment["UITEST_OUT"] { base = URL(fileURLWithPath: path) }
    #endif
    let dir = base.appendingPathComponent(UUID().uuidString)
    try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    return dir.appendingPathComponent(name).appendingPathExtension(ext)
}

func byteCount(_ url: URL) -> Int {
    (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
}

func sizeText(_ url: URL) -> String {
    ByteCountFormatter.string(fromByteCount: Int64(byteCount(url)), countStyle: .file)
}

struct Stamp: Identifiable {
    let id = UUID()
    var page: Int
    var image: UIImage
    var center: CGPoint   // יחסי: 0 עד 1
    var width: CGFloat    // חלק מרוחב העמוד
}

enum PDFEngine {
    static func open(_ url: URL) throws -> PDFDocument {
        guard let doc = PDFDocument(url: url) else { throw AppError("לא הצלחתי לפתוח את הקובץ") }
        if doc.isLocked { throw AppError("הקובץ נעול בסיסמה") }
        return doc
    }

    static func pageSize(_ page: PDFPage) -> CGSize {
        let b = page.bounds(for: .cropBox)
        return page.rotation % 180 == 0 ? b.size : CGSize(width: b.height, height: b.width)
    }

    static func image(_ page: PDFPage, scale: CGFloat) -> UIImage {
        let size = pageSize(page)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        let target = CGSize(width: max(1, size.width * scale), height: max(1, size.height * scale))
        return UIGraphicsImageRenderer(size: target, format: format).image { ctx in
            UIColor.white.setFill()
            ctx.fill(CGRect(origin: .zero, size: target))
            ctx.cgContext.translateBy(x: 0, y: target.height)
            ctx.cgContext.scaleBy(x: scale, y: -scale)
            page.draw(with: .cropBox, to: ctx.cgContext)
        }
    }

    private static func write(_ pdfName: String, _ draw: (UIGraphicsPDFRendererContext) throws -> Void) throws -> URL {
        let url = outURL(pdfName, "pdf")
        var failure: Error?
        let renderer = UIGraphicsPDFRenderer(bounds: CGRect(x: 0, y: 0, width: 595, height: 842))
        try renderer.writePDF(to: url) { ctx in
            do { try draw(ctx) } catch { failure = error }
        }
        if let failure { throw failure }
        return url
    }

    /// מאחד קבצי PDF ותמונות לפי הסדר
    static func merge(_ urls: [URL]) throws -> URL {
        let result = PDFDocument()
        var keep: [PDFDocument] = []
        for url in urls {
            let doc: PDFDocument
            if url.pathExtension.lowercased() == "pdf" {
                doc = try open(url)
            } else {
                doc = try open(try imagesToPDF([try loadImage(url)]))
            }
            keep.append(doc)
            for i in 0..<doc.pageCount {
                if let p = doc.page(at: i)?.copy() as? PDFPage { result.insert(p, at: result.pageCount) }
            }
        }
        let out = outURL("מאוחד", "pdf")
        guard result.pageCount > 0, result.write(to: out) else { throw AppError("המיזוג נכשל") }
        return out
    }

    /// "1-3, 5" -> [0,1,2,4]
    static func parsePages(_ text: String, count: Int) -> [Int] {
        var pages: [Int] = []
        for part in text.split(separator: ",") {
            let nums = part.split(separator: "-").compactMap { Int($0.trimmingCharacters(in: .whitespaces)) }
            guard let a = nums.first else { continue }
            let b = nums.count > 1 ? nums[1] : a
            // מצמצמים לגבולות הקובץ לפני הלולאה: "1-999999999" תקע את האפליקציה
            let first = max(min(a, b), 1), last = min(max(a, b), count)
            if first <= last { for n in first...last { pages.append(n - 1) } }
        }
        return pages
    }

    static func extract(_ url: URL, pages: [Int]) throws -> URL {
        let doc = try open(url)
        let result = PDFDocument()
        for i in pages {
            if let p = doc.page(at: i)?.copy() as? PDFPage { result.insert(p, at: result.pageCount) }
        }
        let out = outURL("עמודים", "pdf")
        guard result.pageCount > 0, result.write(to: out) else { throw AppError("לא נבחרו עמודים") }
        return out
    }

    private static func drawJPEG(_ data: Data, in rect: CGRect, _ cg: CGContext) {
        guard let provider = CGDataProvider(data: data as CFData),
              let img = CGImage(jpegDataProviderSource: provider, decode: nil, shouldInterpolate: true, intent: .defaultIntent) else { return }
        cg.saveGState()
        cg.translateBy(x: 0, y: rect.height)
        cg.scaleBy(x: 1, y: -1)
        cg.draw(img, in: CGRect(origin: .zero, size: rect.size))
        cg.restoreGState()
    }

    /// מקטין עד ליעד (בבתים). כל עמוד הופך לתמונה.
    static func compress(_ url: URL, target: Int) throws -> URL {
        let doc = try open(url)
        let steps: [(CGFloat, CGFloat)] = [(2.0, 0.7), (1.5, 0.6), (1.2, 0.5), (1.0, 0.45), (0.8, 0.35), (0.6, 0.3)]
        var last: URL?
        for (scale, quality) in steps {
            // הניסיון הקודם היה גדול מדי: מוחקים, שלא יישארו עותקים כבדים בטלפון
            if let last { try? FileManager.default.removeItem(at: last.deletingLastPathComponent()) }
            let out = try write("מכווץ") { ctx in
                for i in 0..<doc.pageCount {
                    try autoreleasepool {
                        guard let page = doc.page(at: i) else { return }
                        let rect = CGRect(origin: .zero, size: pageSize(page))
                        ctx.beginPage(withBounds: rect, pageInfo: [:])
                        guard let jpg = image(page, scale: scale).jpegData(compressionQuality: quality) else {
                            throw AppError("הכיווץ נכשל")
                        }
                        drawJPEG(jpg, in: rect, ctx.cgContext)
                    }
                }
            }
            last = out
            if byteCount(out) <= target { break }
        }
        guard let last else { throw AppError("הכיווץ נכשל") }
        return last
    }

    static func toImages(_ url: URL) throws -> [URL] {
        let doc = try open(url)
        var urls: [URL] = []
        for i in 0..<doc.pageCount {
            try autoreleasepool {
                guard let page = doc.page(at: i),
                      let data = image(page, scale: 2).jpegData(compressionQuality: 0.9) else { return }
                let out = outURL("עמוד \(i + 1)", "jpg")
                try data.write(to: out)
                urls.append(out)
            }
        }
        return urls
    }

    static func loadImage(_ url: URL) throws -> UIImage {
        guard let img = UIImage(contentsOfFile: url.path) else { throw AppError("לא הצלחתי לקרוא את התמונה") }
        return img
    }

    static func imagesToPDF(_ images: [UIImage]) throws -> URL {
        if images.isEmpty { throw AppError("לא נבחרו תמונות") }
        return try write("תמונות") { ctx in
            for img in images {
                autoreleasepool {
                    let w: CGFloat = 595
                    let rect = CGRect(x: 0, y: 0, width: w, height: w * img.size.height / max(1, img.size.width))
                    ctx.beginPage(withBounds: rect, pageInfo: [:])
                    let small = resized(img, maxSide: 2000)
                    if let jpg = small.jpegData(compressionQuality: 0.8) { drawJPEG(jpg, in: rect, ctx.cgContext) }
                }
            }
        }
    }

    static func resized(_ img: UIImage, maxSide: CGFloat) -> UIImage {
        let k = min(1, maxSide / max(img.size.width, img.size.height))
        let size = CGSize(width: max(1, img.size.width * k), height: max(1, img.size.height * k))
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        return UIGraphicsImageRenderer(size: size, format: format).image { _ in
            img.draw(in: CGRect(origin: .zero, size: size))
        }
    }

    static func shrink(_ img: UIImage, maxSide: CGFloat) throws -> URL {
        guard let data = resized(img, maxSide: maxSide).jpegData(compressionQuality: 0.75) else {
            throw AppError("ההקטנה נכשלה")
        }
        let out = outURL("תמונה מוקטנת", "jpg")
        try data.write(to: out)
        return out
    }

    /// טביעת חתימה וטקסט, בלי להפוך את העמוד לתמונה
    static func stamp(_ url: URL, stamps: [Stamp]) throws -> URL {
        let doc = try open(url)
        return try write("חתום") { ctx in
            for i in 0..<doc.pageCount {
                guard let page = doc.page(at: i) else { continue }
                let size = pageSize(page)
                ctx.beginPage(withBounds: CGRect(origin: .zero, size: size), pageInfo: [:])
                let cg = ctx.cgContext
                cg.saveGState()
                cg.translateBy(x: 0, y: size.height)
                cg.scaleBy(x: 1, y: -1)
                page.draw(with: .cropBox, to: cg)
                cg.restoreGState()
                for s in stamps where s.page == i {
                    let w = s.width * size.width
                    let h = w * s.image.size.height / max(1, s.image.size.width)
                    s.image.draw(in: CGRect(x: s.center.x * size.width - w / 2,
                                            y: s.center.y * size.height - h / 2, width: w, height: h))
                }
            }
        }
    }

    static func textImage(_ text: String, size: CGFloat = 60, color: UIColor = .black, background: UIColor? = nil) -> UIImage {
        let style = NSMutableParagraphStyle()
        style.alignment = .center
        style.baseWritingDirection = .rightToLeft
        let attrs: [NSAttributedString.Key: Any] = [.font: UIFont.systemFont(ofSize: size, weight: .semibold),
                                                    .foregroundColor: color, .paragraphStyle: style]
        let str = text as NSString
        let box = str.boundingRect(with: CGSize(width: 2000, height: 2000), options: .usesLineFragmentOrigin,
                                   attributes: attrs, context: nil)
        let pad = size * 0.3
        let total = CGSize(width: ceil(box.width) + pad * 2, height: ceil(box.height) + pad * 2)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = false
        return UIGraphicsImageRenderer(size: total, format: format).image { ctx in
            if let background {
                background.setFill()
                UIBezierPath(roundedRect: CGRect(origin: .zero, size: total), cornerRadius: pad).fill()
            }
            str.draw(with: CGRect(x: pad, y: pad, width: ceil(box.width), height: ceil(box.height)),
                     options: .usesLineFragmentOrigin, attributes: attrs, context: nil)
        }
    }

    /// טקסט מה-PDF; עמוד סרוק מקבל זיהוי תווים במכשיר (עברית נתמכת רק אם המערכת תומכת)
    static func text(_ url: URL) throws -> [String] {
        let doc = try open(url)
        var pages: [String] = []
        for i in 0..<doc.pageCount {
            guard let page = doc.page(at: i) else { continue }
            var t = page.string ?? ""
            if t.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, let cg = image(page, scale: 2).cgImage {
                let request = VNRecognizeTextRequest()
                request.recognitionLevel = .accurate
                request.automaticallyDetectsLanguage = true
                try VNImageRequestHandler(cgImage: cg).perform([request])
                t = (request.results ?? []).compactMap { $0.topCandidates(1).first?.string }.joined(separator: "\n")
            }
            pages.append(t)
        }
        return pages
    }
}
