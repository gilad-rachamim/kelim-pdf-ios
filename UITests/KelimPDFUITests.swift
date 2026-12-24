import XCTest
import PDFKit
import AVFoundation

final class KelimPDFUITests: XCTestCase {
    private var app = XCUIApplication()
    private var work = URL(fileURLWithPath: "/")
    private var out = URL(fileURLWithPath: "/")

    override func setUpWithError() throws {
        continueAfterFailure = false
        work = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        out = work.appendingPathComponent("out")
        try FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
    }

    // MARK: קבצי דוגמה

    private func pdf(_ name: String, pages: Int, noise: Bool = false) throws -> URL {
        let url = work.appendingPathComponent(name)
        let renderer = UIGraphicsPDFRenderer(bounds: CGRect(x: 0, y: 0, width: 595, height: 842))
        try renderer.writePDF(to: url) { ctx in
            for i in 1...pages {
                ctx.beginPage()
                if noise { noiseImage(900, 1270).draw(in: ctx.pdfContextBounds) }
                ("Hello Page \(i)" as NSString).draw(at: CGPoint(x: 60, y: 60), withAttributes: [.font: UIFont.systemFont(ofSize: 40)])
            }
        }
        return url
    }

    private func noiseImage(_ w: Int, _ h: Int) -> UIImage {
        var bytes = [UInt8](repeating: 255, count: w * h * 4)
        for i in 0..<(w * h) { for c in 0..<3 { bytes[i * 4 + c] = UInt8.random(in: 0...255) } }
        let ctx = CGContext(data: &bytes, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
        return UIImage(cgImage: ctx.makeImage()!)
    }

    private func photo() throws -> URL {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let img = UIGraphicsImageRenderer(size: CGSize(width: 3000, height: 2000), format: format).image { c in
            UIColor.orange.setFill()
            c.fill(CGRect(x: 0, y: 0, width: 3000, height: 2000))
        }
        let url = work.appendingPathComponent("photo.jpg")
        try XCTUnwrap(img.jpegData(compressionQuality: 0.9)).write(to: url)
        return url
    }

    private func video() throws -> URL {
        let source = try XCTUnwrap(Bundle(for: Self.self).url(forResource: "sample", withExtension: "mp4"))
        let url = work.appendingPathComponent("clip.mp4")
        try FileManager.default.copyItem(at: source, to: url)
        return url
    }

    // MARK: עזרים

    private func launch(_ samples: [URL] = [], skipGuide: Bool = true, reset: Bool = true) {
        app.terminate()
        app.launchEnvironment = ["UITEST_OUT": out.path, "UITEST_SAMPLE": samples.map(\.path).joined(separator: "|")]
        if reset { app.launchEnvironment["UITEST_RESET"] = "1" }
        app.launchArguments = ["-AppleLanguages", "(he)", "-AppleLocale", "he_IL"]
        if skipGuide { app.launchArguments += ["-seenGuide", "YES"] }
        app.launch()
    }

    private func shot(_ name: String) {
        let a = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        a.name = name
        a.lifetime = .keepAlways
        add(a)
    }

    // טקסט עם ערך משתנה מקבל תווי כיווניות בלתי נראים (U+2068), ולכן מתעלמים מתווי Cf
    private func like(_ part: String) -> NSPredicate {
        let p = part.map { NSRegularExpression.escapedPattern(for: String($0)) }.joined(separator: "\\p{Cf}*")
        return NSPredicate(format: "label MATCHES %@", "(?s).*\(p).*")
    }

    private func button(_ part: String) -> XCUIElement {
        app.buttons.matching(like(part)).firstMatch
    }

    private func has(_ part: String, _ wait: TimeInterval = 20) -> Bool {
        app.staticTexts.matching(like(part)).firstMatch.waitForExistence(timeout: wait)
    }

    private func scrollTo(_ element: XCUIElement, file: StaticString = #filePath, line: UInt = #line) {
        _ = element.waitForExistence(timeout: 5)
        for _ in 0..<8 where !(element.exists && element.isHittable) { app.swipeUp(velocity: .slow) }
        XCTAssertTrue(element.exists, "missing \(element)", file: file, line: line)
    }

    private func tap(_ element: XCUIElement, file: StaticString = #filePath, line: UInt = #line) {
        scrollTo(element, file: file, line: line)
        element.tap()
    }

    /// פותח את הקובץ ובוחר כלי מכרטיס "מה לעשות איתו"
    private func open(_ tool: String, _ samples: [URL]) {
        launch(samples)
        tap(app.buttons[tool].firstMatch)
        XCTAssertTrue(app.navigationBars[tool].waitForExistence(timeout: 10))
    }

    private func outputs(_ ext: String) -> [URL] {
        let all = FileManager.default.enumerator(at: out, includingPropertiesForKeys: nil)?.compactMap { $0 as? URL } ?? []
        return all.filter { $0.pathExtension == ext }
    }

    private func waitResult(_ wait: TimeInterval = 60) {
        let share = button("שמירה או שליחה")
        for _ in 0..<6 where !share.waitForExistence(timeout: wait / 6) { app.swipeUp(velocity: .slow) }
        XCTAssertTrue(share.exists, "no result")
    }

    private func run(_ tool: String) {
        // בכותרת הניווט אותו שם; הכפתור הוא בתוך הטופס
        tap(app.collectionViews.buttons[tool].firstMatch)
        waitResult()
    }

    private func pageCount(_ url: URL) -> Int { PDFDocument(url: url)?.pageCount ?? 0 }
    private func size(_ url: URL) -> Int { (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0 }

    /// כמות הפיקסלים הכהים באמצע העמוד הראשון
    private func ink(_ url: URL) -> Int {
        guard let page = PDFDocument(url: url)?.page(at: 0),
              let cg = page.thumbnail(of: CGSize(width: 300, height: 424), for: .cropBox).cgImage else { return -1 }
        let w = cg.width, h = cg.height
        var bytes = [UInt8](repeating: 255, count: w * h * 4)
        let ctx = CGContext(data: &bytes, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
        ctx.draw(cg, in: CGRect(x: 0, y: 0, width: w, height: h))
        var dark = 0
        for y in h / 4..<h * 3 / 4 { for x in 0..<w where bytes[(y * w + x) * 4] < 128 { dark += 1 } }
        return dark
    }

    // MARK: מסך הבית

    func testFirstRunGuideAndPicker() {
        launch(skipGuide: false)
        XCTAssertTrue(has("PDF ווידאו במקום אחד"))
        tap(app.buttons["הבא"])
        tap(app.buttons["הבא"])
        tap(app.buttons["מתחילים"])
        XCTAssertTrue(has("מה יש לכם ביד?"))
        launch(skipGuide: false, reset: false)
        XCTAssertTrue(has("מה יש לכם ביד?"))
        XCTAssertFalse(app.buttons["דלג"].waitForExistence(timeout: 2), "guide shown again")
        shot("0-home")
        tap(button("פתיחת קובץ"))
        sleep(3)
        shot("0-picker")
        XCTAssertFalse(button("פתיחת קובץ").isHittable, "file picker did not open")
    }

    func testEveryToolScreenOpens() {
        launch()
        for tool in ["עריכת וידאו", "חתימה על PDF", "מיזוג PDF", "כיווץ PDF", "פיצול PDF", "תמונות וסריקה ל-PDF",
                     "PDF לתמונה", "Word ל-PDF", "PDF ל-Word", "הקטנת תמונה"] {
            tap(button(tool))
            XCTAssertTrue(app.navigationBars[tool].waitForExistence(timeout: 10), tool)
            app.navigationBars[tool].buttons.firstMatch.tap()
            XCTAssertTrue(app.navigationBars["עורך PDF ווידאו"].waitForExistence(timeout: 10), tool)
            app.swipeDown()
        }
    }

    // MARK: PDF

    func testMergeTwoFilesAndShare() throws {
        open("מיזוג PDF", [try pdf("a.pdf", pages: 3), try pdf("b.pdf", pages: 2)])
        XCTAssertTrue(has("a.pdf"))
        XCTAssertTrue(has("b.pdf"))
        run("מיזוג PDF")
        let file = try XCTUnwrap(outputs("pdf").first)
        XCTAssertEqual(pageCount(file), 5)
        XCTAssertTrue(PDFDocument(url: file)?.string?.contains("Hello Page 3") ?? false)
        shot("1-merge")
        tap(button("שמירה או שליחה"))
        XCTAssertTrue(app.otherElements["ActivityListView"].waitForExistence(timeout: 15), "share sheet did not open")
    }

    private func split(_ pages: String) throws {
        open("פיצול PDF", [try pdf("five.pdf", pages: 5)])
        XCTAssertTrue(has("יש 5"))
        let field = app.textFields.firstMatch
        tap(field)
        field.typeText(pages)
        tap(app.collectionViews.buttons["פיצול PDF"].firstMatch)
    }

    func testSplitPages() throws {
        try split("2-3, 5")
        waitResult()
        let file = try XCTUnwrap(outputs("pdf").first)
        XCTAssertEqual(pageCount(file), 3)
        let text = PDFDocument(url: file)?.string ?? ""
        XCTAssertTrue(text.contains("Hello Page 2") && text.contains("Hello Page 5"))
        XCTAssertFalse(text.contains("Hello Page 1") || text.contains("Hello Page 4"))
    }

    func testSplitPagesOutOfRange() throws {
        try split("9")
        XCTAssertTrue(has("לא נבחרו עמודים"))
        XCTAssertTrue(outputs("pdf").isEmpty)
    }

    func testCompressBigFile() throws {
        let source = try pdf("heavy.pdf", pages: 2, noise: true)
        XCTAssertGreaterThan(size(source), 2_000_000)
        open("כיווץ PDF", [source])
        run("כיווץ PDF")
        let file = try XCTUnwrap(outputs("pdf").first)
        XCTAssertLessThanOrEqual(size(file), 2_000_000)
        XCTAssertEqual(pageCount(file), 2)
    }

    func testCompressAlreadySmallFile() throws {
        open("כיווץ PDF", [try pdf("small.pdf", pages: 1)])
        tap(app.collectionViews.buttons["כיווץ PDF"].firstMatch)
        XCTAssertTrue(has("הקובץ כבר קטן"))
    }

    func testPDFToImages() throws {
        open("PDF לתמונה", [try pdf("a.pdf", pages: 3)])
        run("PDF לתמונה")
        XCTAssertEqual(outputs("jpg").count, 3)
        for url in outputs("jpg") { XCTAssertEqual(UIImage(contentsOfFile: url.path)?.size.width, 1190) }
    }

    func testImageToPDF() throws {
        open("תמונות וסריקה ל-PDF", [try photo()])
        run("תמונות וסריקה ל-PDF")
        XCTAssertEqual(pageCount(try XCTUnwrap(outputs("pdf").first)), 1)
    }

    func testShrinkImage() throws {
        open("הקטנת תמונה", [try photo()])
        run("הקטנת תמונה")
        let image = try XCTUnwrap(UIImage(contentsOfFile: try XCTUnwrap(outputs("jpg").first).path))
        XCTAssertEqual(image.size.width, 1600)
    }

    func testPDFToWordAndBack() throws {
        open("PDF ל-Word", [try pdf("a.pdf", pages: 2)])
        run("PDF ל-Word")
        let docx = try XCTUnwrap(outputs("docx").first)
        XCTAssertNotNil(try Data(contentsOf: docx).range(of: Data("Hello Page 2".utf8)))
        open("Word ל-PDF", [docx])
        run("Word ל-PDF")
        let file = try XCTUnwrap(outputs("pdf").first)
        let text = PDFDocument(url: file)?.string ?? ""
        XCTAssertTrue(text.contains("Hello Page 1"), "text lost: \(text)")
    }

    func testLockedAndBrokenFilesShowErrors() throws {
        let locked = work.appendingPathComponent("locked.pdf")
        let doc = try XCTUnwrap(PDFDocument(url: try pdf("a.pdf", pages: 1)))
        XCTAssertTrue(doc.write(to: locked, withOptions: [.userPasswordOption: "x1", .ownerPasswordOption: "x2"]))
        open("כיווץ PDF", [locked])
        tap(app.collectionViews.buttons["כיווץ PDF"].firstMatch)
        XCTAssertTrue(has("נעול בסיסמה"))
        let broken = work.appendingPathComponent("broken.pdf")
        try Data("not a pdf".utf8).write(to: broken)
        open("כיווץ PDF", [broken])
        tap(app.collectionViews.buttons["כיווץ PDF"].firstMatch)
        XCTAssertTrue(has("לא הצלחתי לפתוח"))
    }

    // MARK: חתימה

    private var create: XCUIElement { app.buttons["יצירת הקובץ החתום"] }

    func testSignWithDateAndText() throws {
        let source = try pdf("form.pdf", pages: 2)
        XCTAssertEqual(ink(source), 0)
        open("חתימה על PDF", [source])
        XCTAssertTrue(has("עמוד 1 מתוך 2"))
        scrollTo(create)
        XCTAssertFalse(create.isEnabled, "nothing to stamp yet")
        tap(button("הוספת תאריך"))
        tap(button("הוספת טקסט"))
        let field = app.alerts.textFields.firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        field.typeText("Gilad Test")
        app.alerts.buttons["הוספה"].tap()
        tap(create)
        waitResult()
        let file = try XCTUnwrap(outputs("pdf").first)
        XCTAssertEqual(pageCount(file), 2)
        XCTAssertGreaterThan(ink(file), 20, "stamp not on the page")
        shot("2-signed")
    }

    func testDrawSignature() throws {
        open("חתימה על PDF", [try pdf("form.pdf", pages: 1)])
        tap(button("חתימה באצבע"))
        let title = app.staticTexts["חותמים כאן"]
        XCTAssertTrue(title.waitForExistence(timeout: 10))
        let start = title.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
        let a = start.withOffset(CGVector(dx: -80, dy: 80)), b = start.withOffset(CGVector(dx: 80, dy: 150))
        a.press(forDuration: 0.05, thenDragTo: b)
        b.press(forDuration: 0.05, thenDragTo: start.withOffset(CGVector(dx: -60, dy: 150)))
        shot("3-pad")
        app.buttons["אישור"].tap()
        tap(create)
        waitResult()
        XCTAssertGreaterThan(ink(try XCTUnwrap(outputs("pdf").first)), 20, "signature not on the page")
    }

    // MARK: וידאו

    private func openVideo() throws {
        open("עריכת וידאו", [try video()])
        XCTAssertTrue(has("clip.mp4"))
    }

    private func makeVideo(_ ext: String = "mp4") throws -> AVURLAsset {
        tap(app.buttons["יצירת הסרטון"])
        waitResult(120)
        return AVURLAsset(url: try XCTUnwrap(outputs(ext).first))
    }

    private func seconds(_ asset: AVURLAsset) -> Double { asset.duration.seconds }
    private func frame(_ asset: AVURLAsset) -> CGSize { asset.tracks(withMediaType: .video).first?.naturalSize ?? .zero }

    func testVideoExportAsIs() throws {
        try openVideo()
        shot("4-video")
        let result = try makeVideo()
        XCTAssertEqual(seconds(result), 3, accuracy: 0.3)
        XCTAssertEqual(frame(result), CGSize(width: 640, height: 360))
        XCTAssertFalse(result.tracks(withMediaType: .audio).isEmpty)
    }

    func testVideoFastMutedWithText() throws {
        try openVideo()
        let field = app.textFields["כותרת על הסרטון"]
        tap(field)
        field.typeText("shalom\n")
        tap(app.buttons["2×"])
        let mute = app.switches["להשתיק"]
        scrollTo(mute)
        let knob = mute.switches.firstMatch
        (knob.exists ? knob : mute).tap()
        let result = try makeVideo()
        XCTAssertEqual(seconds(result), 1.5, accuracy: 0.3)
        XCTAssertTrue(result.tracks(withMediaType: .audio).isEmpty, "muted video has sound")
    }

    func testVideoTrimAndRotate() throws {
        try openVideo()
        let end = app.sliders["סוף"]
        scrollTo(end)
        // בעברית הסליידר הפוך (הסוף בצד שמאל) ו-adjust לא מוצא את הידית, ולכן גוררים אותה ידנית לאמצע
        end.coordinate(withNormalizedOffset: CGVector(dx: 0.04, dy: 0.5))
            .press(forDuration: 0.2, thenDragTo: end.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)))
        XCTAssertEqual(Double(String(describing: end.value ?? "").filter { "0123456789.".contains($0) }) ?? -1, 1.5, accuracy: 0.4, "end slider did not move")
        tap(button("סיבוב ברבע"))
        let result = try makeVideo()
        XCTAssertEqual(seconds(result), 1.5, accuracy: 0.5)
        XCTAssertEqual(frame(result), CGSize(width: 360, height: 640))
    }

    func testVideoAudioOnly() throws {
        try openVideo()
        let only = app.switches["לשמור רק את הקול"]
        scrollTo(only)
        let knob = only.switches.firstMatch
        (knob.exists ? knob : only).tap()
        let result = try makeVideo("m4a")
        XCTAssertEqual(seconds(result), 3, accuracy: 0.3)
        XCTAssertTrue(result.tracks(withMediaType: .video).isEmpty)
        XCTAssertFalse(result.tracks(withMediaType: .audio).isEmpty)
    }
}
