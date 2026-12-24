import SwiftUI
import PhotosUI

struct ToolView: View {
    let tool: Tool
    var initial: URL?

    @State private var files: [URL] = []
    @State private var results: [URL] = []
    @State private var picking = false
    @State private var photos: [PhotosPickerItem] = []
    @State private var scanning = false
    @State private var busy = false
    @State private var error: String?
    @State private var pages = ""
    @State private var pageCount = 0
    @State private var targetMB = 2
    @State private var side = 1600

    private var many: Bool { tool == .merge || tool == .fromImages }

    var body: some View {
        Form {
            Section {
                ForEach(files, id: \.self) { Text($0.lastPathComponent).lineLimit(1) }
                    .onDelete { files.remove(atOffsets: $0); results = [] }
                    .onMove { files.move(fromOffsets: $0, toOffset: $1); results = [] }
                Button { picking = true } label: {
                    Label(many && !files.isEmpty ? "הוספת קבצים" : "בחירת קובץ", systemImage: "folder")
                }
                if tool == .fromImages || tool == .shrink || tool == .merge {
                    PhotosPicker(selection: $photos, maxSelectionCount: many ? 30 : 1, matching: .images) {
                        Label("מהגלריה", systemImage: "photo")
                    }
                }
                if tool == .fromImages && VNDocumentCameraAvailability.supported {
                    Button { scanning = true } label: { Label("סריקה במצלמה", systemImage: "doc.viewfinder") }
                }
            } header: {
                Text(tool.hint)
            } footer: {
                if many && files.count > 1 { Text("לחיצה ארוכה וגרירה משנה את הסדר. החלקה מוחקת.") }
            }

            if tool == .split && !files.isEmpty {
                Section("אילו עמודים? (יש \(pageCount))") {
                    TextField("למשל 1-3, 5", text: $pages)
                        .keyboardType(.numbersAndPunctuation)
                }
            }
            if tool == .compress {
                Section {
                    Picker("גודל מבוקש", selection: $targetMB) {
                        ForEach([1, 2, 5, 10], id: \.self) { Text("עד \($0) מ״ב").tag($0) }
                    }
                } footer: {
                    Text("בכיווץ כל עמוד הופך לתמונה, ולכן אי אפשר לסמן בו טקסט. המקור לא משתנה.")
                }
            }
            if tool == .shrink {
                Section {
                    Picker("צלע ארוכה", selection: $side) {
                        ForEach([800, 1200, 1600, 2400], id: \.self) { Text("\($0) פיקסלים").tag($0) }
                    }
                }
            }

            Section {
                Button { Task { await run() } } label: {
                    HStack {
                        Text(tool.title).font(.headline)
                        if busy { Spacer(); ProgressView() }
                    }
                }
                .disabled(files.isEmpty || busy)
                if let error { Text(error).foregroundStyle(.red) }
            }

            if !results.isEmpty { ResultSection(files: results).id(results) }
        }
        .navigationTitle(tool.title)
        .navigationBarTitleDisplayMode(.inline)
        .fileImporter(isPresented: $picking, allowedContentTypes: tool.types, allowsMultipleSelection: many) { result in
            if case .success(let urls) = result { add(urls.compactMap { try? importFile($0) }) }
        }
        .onChange(of: photos) { Task { await loadPhotos() } }
        .fullScreenCover(isPresented: $scanning) {
            Scanner { images in
                scanning = false
                add(images.compactMap { save($0) })
            }
            .ignoresSafeArea()
        }
        .onAppear {
            guard files.isEmpty, let initial else { return }
            add([initial])
            #if DEBUG
            if many { add(testSamples.dropFirst().compactMap { try? importFile($0) }) }
            #endif
        }
    }

    private func save(_ image: UIImage) -> URL? {
        let url = outURL("תמונה \(files.count + 1)", "jpg")
        guard let data = image.jpegData(compressionQuality: 0.9), (try? data.write(to: url)) != nil else { return nil }
        return url
    }

    private func add(_ urls: [URL]) {
        guard !urls.isEmpty else { return }
        files = many ? files + urls : [urls[0]]
        results = []
        error = nil
        if tool == .split { pageCount = (try? PDFEngine.open(files[0]).pageCount) ?? 0 }
    }

    private func loadPhotos() async {
        let items = photos
        if items.isEmpty { return }
        photos = []
        for item in items {
            if let data = try? await item.loadTransferable(type: Data.self), let img = UIImage(data: data),
               let url = save(img) {
                add([url])
            }
        }
    }

    private func run() async {
        busy = true
        error = nil
        results = []
        defer { busy = false }
        let tool = tool, files = files, pages = pages, count = pageCount, mb = targetMB, side = side
        do {
            if tool == .wordToPDF {
                results = [try await WordConverter().convert(files[0])]
                return
            }
            results = try await Task.detached(priority: .userInitiated) { () throws -> [URL] in
                switch tool {
                case .merge: return [try PDFEngine.merge(files)]
                case .compress:
                    let out = try PDFEngine.compress(files[0], target: mb * 1_000_000)
                    if byteCount(out) >= byteCount(files[0]) { throw AppError("הקובץ כבר קטן, הכיווץ לא עוזר") }
                    return [out]
                case .split: return [try PDFEngine.extract(files[0], pages: PDFEngine.parsePages(pages, count: count))]
                case .toImages: return try PDFEngine.toImages(files[0])
                case .fromImages: return [try PDFEngine.imagesToPDF(try files.map { try PDFEngine.loadImage($0) })]
                case .pdfToWord: return [try DocxEngine.write(pages: try PDFEngine.text(files[0]))]
                case .shrink: return [try PDFEngine.shrink(try PDFEngine.loadImage(files[0]), maxSide: CGFloat(side))]
                default: return []
                }
            }.value
        } catch {
            self.error = error.localizedDescription
        }
    }
}

import VisionKit
enum VNDocumentCameraAvailability {
    @MainActor static var supported: Bool { VNDocumentCameraViewController.isSupported }
}
