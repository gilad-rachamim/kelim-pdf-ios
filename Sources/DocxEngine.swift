import UIKit
import WebKit

/// PDF ל-Word: קובץ docx מינימלי (זיפ ללא דחיסה)
enum DocxEngine {
    static func write(pages: [String]) throws -> URL {
        if pages.joined().trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            throw AppError("לא נמצא טקסט בקובץ (ייתכן שהוא סריקה)")
        }
        func esc(_ s: String) -> String {
            String(s.unicodeScalars.filter { $0.value >= 32 || $0 == "\t" })
                .replacingOccurrences(of: "&", with: "&amp;")
                .replacingOccurrences(of: "<", with: "&lt;")
                .replacingOccurrences(of: ">", with: "&gt;")
        }
        var body = ""
        for (i, page) in pages.enumerated() {
            if i > 0 { body += "<w:p><w:r><w:br w:type=\"page\"/></w:r></w:p>" }
            for line in page.components(separatedBy: .newlines) {
                body += "<w:p><w:pPr><w:bidi/></w:pPr><w:r><w:rPr><w:rtl/></w:rPr><w:t xml:space=\"preserve\">\(esc(line))</w:t></w:r></w:p>"
            }
        }
        let head = "<?xml version=\"1.0\" encoding=\"UTF-8\" standalone=\"yes\"?>"
        let files: [(String, String)] = [
            ("[Content_Types].xml", head + "<Types xmlns=\"http://schemas.openxmlformats.org/package/2006/content-types\"><Default Extension=\"rels\" ContentType=\"application/vnd.openxmlformats-package.relationships+xml\"/><Default Extension=\"xml\" ContentType=\"application/xml\"/><Override PartName=\"/word/document.xml\" ContentType=\"application/vnd.openxmlformats-officedocument.wordprocessingml.document.main+xml\"/></Types>"),
            ("_rels/.rels", head + "<Relationships xmlns=\"http://schemas.openxmlformats.org/package/2006/relationships\"><Relationship Id=\"rId1\" Type=\"http://schemas.openxmlformats.org/officeDocument/2006/relationships/officeDocument\" Target=\"word/document.xml\"/></Relationships>"),
            ("word/document.xml", head + "<w:document xmlns:w=\"http://schemas.openxmlformats.org/wordprocessingml/2006/main\"><w:body>\(body)</w:body></w:document>")
        ]
        let out = outURL("מסמך", "docx")
        try zip(files.map { ($0.0, Data($0.1.utf8)) }).write(to: out)
        return out
    }

    private static func crc32(_ data: Data) -> UInt32 {
        var table = [UInt32](repeating: 0, count: 256)
        for i in 0..<256 {
            var c = UInt32(i)
            for _ in 0..<8 { c = c & 1 == 1 ? 0xEDB88320 ^ (c >> 1) : c >> 1 }
            table[i] = c
        }
        var crc: UInt32 = 0xFFFFFFFF
        for b in data { crc = table[Int((crc ^ UInt32(b)) & 0xFF)] ^ (crc >> 8) }
        return crc ^ 0xFFFFFFFF
    }

    private static func zip(_ entries: [(String, Data)]) -> Data {
        var out = Data()
        var central = Data()
        func u16(_ d: inout Data, _ v: Int) { d.append(UInt8(v & 0xFF)); d.append(UInt8((v >> 8) & 0xFF)) }
        func u32(_ d: inout Data, _ v: UInt32) { u16(&d, Int(v & 0xFFFF)); u16(&d, Int(v >> 16)) }
        for (name, data) in entries {
            let n = Data(name.utf8)
            let offset = UInt32(out.count)
            let crc = crc32(data)
            u32(&out, 0x04034b50); u16(&out, 20); u16(&out, 0x800); u16(&out, 0); u16(&out, 0); u16(&out, 0x21)
            u32(&out, crc); u32(&out, UInt32(data.count)); u32(&out, UInt32(data.count))
            u16(&out, n.count); u16(&out, 0)
            out.append(n); out.append(data)
            u32(&central, 0x02014b50); u16(&central, 20); u16(&central, 20); u16(&central, 0x800); u16(&central, 0)
            u16(&central, 0); u16(&central, 0x21)
            u32(&central, crc); u32(&central, UInt32(data.count)); u32(&central, UInt32(data.count))
            u16(&central, n.count); u16(&central, 0); u16(&central, 0); u16(&central, 0); u16(&central, 0)
            u32(&central, 0); u32(&central, offset)
            central.append(n)
        }
        let start = UInt32(out.count)
        out.append(central)
        u32(&out, 0x06054b50); u16(&out, 0); u16(&out, 0); u16(&out, entries.count); u16(&out, entries.count)
        u32(&out, UInt32(central.count)); u32(&out, start); u16(&out, 0)
        return out
    }
}

/// Word ל-PDF: מנוע התצוגה של המערכת מציג docx, ואנחנו מדפיסים אותו ל-PDF
@MainActor
final class WordConverter: NSObject, WKNavigationDelegate {
    private var web: WKWebView?
    private var waiting: CheckedContinuation<Void, Error>?

    func convert(_ url: URL) async throws -> URL {
        let web = WKWebView(frame: CGRect(x: 0, y: 0, width: 595, height: 842))
        self.web = web
        web.navigationDelegate = self
        try await withCheckedThrowingContinuation { (c: CheckedContinuation<Void, Error>) in
            waiting = c
            web.loadFileURL(url, allowingReadAccessTo: url.deletingLastPathComponent())
        }
        try await Task.sleep(nanoseconds: 700_000_000)
        let renderer = UIPrintPageRenderer()
        renderer.addPrintFormatter(web.viewPrintFormatter(), startingAtPageAt: 0)
        let paper = CGRect(x: 0, y: 0, width: 595, height: 842)
        renderer.setValue(paper, forKey: "paperRect")
        renderer.setValue(paper.insetBy(dx: 30, dy: 30), forKey: "printableRect")
        let data = NSMutableData()
        UIGraphicsBeginPDFContextToData(data, paper, nil)
        for i in 0..<renderer.numberOfPages {
            UIGraphicsBeginPDFPage()
            renderer.drawPage(at: i, in: UIGraphicsGetPDFContextBounds())
        }
        UIGraphicsEndPDFContext()
        self.web = nil
        if data.length < 500 { throw AppError("ההמרה נכשלה") }
        let out = outURL(url.deletingPathExtension().lastPathComponent, "pdf")
        try (data as Data).write(to: out)
        return out
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) { waiting?.resume(); waiting = nil }
    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        waiting?.resume(throwing: error); waiting = nil
    }
    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        waiting?.resume(throwing: error); waiting = nil
    }
}
