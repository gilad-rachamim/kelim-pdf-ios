import SwiftUI
import PencilKit
import PDFKit

struct SignView: View {
    var initial: URL?

    @State private var file: URL?
    @State private var page = 0
    @State private var count = 0
    @State private var image: UIImage?
    @State private var stamps: [Stamp] = []
    @State private var selected: UUID?
    @State private var picking = false
    @State private var drawing = false
    @State private var typing = false
    @State private var text = ""
    @State private var result: URL?
    @State private var error: String?

    var body: some View {
        Form {
            Section {
                Button { picking = true } label: {
                    Label(file?.lastPathComponent ?? "בחירת PDF", systemImage: "folder")
                }
            }
            if let image {
                Section {
                    canvas(image)
                    if count > 1 {
                        Stepper("עמוד \(page + 1) מתוך \(count)", value: $page, in: 0...max(0, count - 1))
                    }
                } footer: { Text("גוררים את החתימה או הטקסט למקום. לחיצה בוחרת לשינוי גודל.") }

                Section {
                    Button { drawing = true } label: { Label("חתימה באצבע", systemImage: "signature") }
                    Button { text = ""; typing = true } label: { Label("הוספת טקסט", systemImage: "character.cursor.ibeam") }
                    Button { add(PDFEngine.textImage(Date.now.formatted(.dateTime.day().month(.defaultDigits).year().locale(Locale(identifier: "he_IL"))))) } label: {
                        Label("הוספת תאריך", systemImage: "calendar")
                    }
                    if let i = stamps.firstIndex(where: { $0.id == selected }) {
                        Slider(value: $stamps[i].width, in: 0.08...0.8) { Text("גודל") }
                        Button(role: .destructive) { stamps.remove(at: i) } label: { Label("מחיקת הפריט", systemImage: "trash") }
                    }
                }
                Section {
                    Button("יצירת הקובץ החתום") { make() }
                        .font(.headline)
                        .disabled(stamps.isEmpty)
                }
            }
            if let error { Text(error).foregroundStyle(.red) }
            if let result { ResultSection(files: [result]).id(result) }
        }
        .navigationTitle("חתימה על PDF")
        .navigationBarTitleDisplayMode(.inline)
        .fileImporter(isPresented: $picking, allowedContentTypes: [.pdf]) { r in
            if case .success(let url) = r, let copy = try? importFile(url) { open(copy) }
        }
        .sheet(isPresented: $drawing) {
            SignaturePad { img in
                drawing = false
                if let img { add(img, width: 0.35) }
            }
            .environment(\.layoutDirection, .rightToLeft)
        }
        .alert("טקסט להוספה", isPresented: $typing) {
            TextField("שם, ת״ז, הערה", text: $text)
            Button("הוספה") { if !text.isEmpty { add(PDFEngine.textImage(text)) } }
            Button("ביטול", role: .cancel) {}
        }
        .onChange(of: page) { render() }
        .onAppear { if file == nil, let initial { open(initial) } }
    }

    private func canvas(_ image: UIImage) -> some View {
        Image(uiImage: image)
            .resizable()
            .scaledToFit()
            .overlay {
                GeometryReader { geo in
                    ForEach($stamps) { $s in
                        if s.page == page {
                            Image(uiImage: s.image)
                                .resizable()
                                .scaledToFit()
                                .frame(width: s.width * geo.size.width)
                                .border(selected == s.id ? Color.blue : .clear)
                                .position(x: s.center.x * geo.size.width, y: s.center.y * geo.size.height)
                                .onTapGesture { selected = s.id }
                                .gesture(DragGesture(coordinateSpace: .named("page")).onChanged { g in
                                    selected = s.id
                                    s.center = CGPoint(x: min(1, max(0, g.location.x / geo.size.width)),
                                                       y: min(1, max(0, g.location.y / geo.size.height)))
                                })
                        }
                    }
                }
                .coordinateSpace(name: "page")
                // קואורדינטות העמוד נמדדות משמאל
                .environment(\.layoutDirection, .leftToRight)
            }
    }

    private func open(_ url: URL) {
        do {
            count = try PDFEngine.open(url).pageCount
            file = url
            page = 0
            stamps = []
            result = nil
            error = nil
            render()
        } catch {
            self.error = error.localizedDescription
        }
    }

    private func render() {
        guard let file, let p = PDFDocument(url: file)?.page(at: page) else { return }
        image = PDFEngine.image(p, scale: 2)
    }

    private func add(_ img: UIImage, width: CGFloat = 0.3) {
        let stamp = Stamp(page: page, image: img, center: CGPoint(x: 0.5, y: 0.5), width: width)
        stamps.append(stamp)
        selected = stamp.id
        result = nil
    }

    private func make() {
        guard let file else { return }
        do { result = try PDFEngine.stamp(file, stamps: stamps) } catch { self.error = error.localizedDescription }
    }
}

struct SignaturePad: View {
    let done: (UIImage?) -> Void
    @State private var canvas = PKCanvasView()

    var body: some View {
        NavigationStack {
            VStack {
                Text("חותמים כאן").foregroundStyle(.secondary)
                Canvas_(canvas: canvas)
                    .frame(height: 240)
                    .background(Color.white)
                    .clipShape(RoundedRectangle(cornerRadius: 12))
                Button("ניקוי") { canvas.drawing = PKDrawing() }
                Spacer()
            }
            .padding()
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("סגור") { done(nil) } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("אישור") {
                        let bounds = canvas.drawing.bounds
                        if bounds.isEmpty { done(nil); return }
                        var image = UIImage()
                        UITraitCollection(userInterfaceStyle: .light).performAsCurrent {
                            image = canvas.drawing.image(from: bounds.insetBy(dx: -10, dy: -10), scale: 3)
                        }
                        done(image)
                    }
                }
            }
        }
        .presentationDetents([.medium])
        .interactiveDismissDisabled()
    }

    struct Canvas_: UIViewRepresentable {
        let canvas: PKCanvasView
        func makeUIView(context: Context) -> PKCanvasView {
            canvas.drawingPolicy = .anyInput
            canvas.tool = PKInkingTool(.pen, color: .black, width: 4)
            canvas.overrideUserInterfaceStyle = .light
            canvas.backgroundColor = .white
            return canvas
        }
        func updateUIView(_ view: PKCanvasView, context: Context) {}
    }
}
