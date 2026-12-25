import SwiftUI
import UniformTypeIdentifiers

@main
struct KelimPDFApp: App {
    init() {
        #if DEBUG
        // בדיקות בלבד: מצב נקי
        if ProcessInfo.processInfo.environment["UITEST_RESET"] != nil {
            UserDefaults.standard.removePersistentDomain(forName: Bundle.main.bundleIdentifier!)
        }
        #endif
        SelfTest.runIfAsked()
    }
    var body: some Scene {
        WindowGroup {
            HomeView()
                .environment(\.layoutDirection, .rightToLeft)
                .preferredColorScheme(.dark)
                .tint(Theme.lime)
        }
    }
}

enum Theme {
    static let lime = Color(red: 0.76, green: 0.95, blue: 0.23)
    static let mat = Color(red: 0.11, green: 0.12, blue: 0.13)
    static let card = Color(red: 0.18, green: 0.19, blue: 0.21)
}

/// משטח חיתוך: רשת עדינה
struct CuttingMat: View {
    var body: some View {
        Canvas { ctx, size in
            var path = Path()
            for x in stride(from: 0, through: size.width, by: 28) {
                path.move(to: CGPoint(x: x, y: 0)); path.addLine(to: CGPoint(x: x, y: size.height))
            }
            for y in stride(from: 0, through: size.height, by: 28) {
                path.move(to: CGPoint(x: 0, y: y)); path.addLine(to: CGPoint(x: size.width, y: y))
            }
            ctx.stroke(path, with: .color(Theme.lime.opacity(0.07)), lineWidth: 1)
        }
        .background(Theme.mat)
        .ignoresSafeArea()
    }
}

enum Tool: String, CaseIterable, Identifiable, Hashable {
    case sign, merge, compress, split, toImages, fromImages, wordToPDF, pdfToWord, shrink, video
    var id: String { rawValue }
    var title: String {
        switch self {
        case .sign: return "חתימה על PDF"
        case .merge: return "מיזוג PDF"
        case .compress: return "כיווץ PDF"
        case .split: return "פיצול PDF"
        case .toImages: return "PDF לתמונה"
        case .fromImages: return "תמונות וסריקה ל-PDF"
        case .wordToPDF: return "Word ל-PDF"
        case .pdfToWord: return "PDF ל-Word"
        case .shrink: return "הקטנת תמונה"
        case .video: return "עריכת וידאו"
        }
    }
    var hint: String {
        switch self {
        case .sign: return "ממלאים, חותמים באצבע ושולחים"
        case .merge: return "כמה קבצים לקובץ אחד"
        case .compress: return "מקטינים קובץ כבד"
        case .split: return "מוציאים עמודים"
        case .toImages: return "כל עמוד כתמונה"
        case .fromImages: return "מצלמים או בוחרים"
        case .wordToPDF: return "קובץ docx"
        case .pdfToWord: return "טקסט לעריכה"
        case .shrink: return "לפני שליחה"
        case .video: return "חיתוך, חיבור, טקסט, מהירות, קול וכיווץ"
        }
    }
    var icon: String {
        switch self {
        case .sign: return "signature"
        case .merge: return "square.stack.3d.up"
        case .compress: return "arrow.down.right.and.arrow.up.left"
        case .split: return "scissors"
        case .toImages: return "photo.on.rectangle"
        case .fromImages: return "doc.viewfinder"
        case .wordToPDF: return "doc.richtext"
        case .pdfToWord: return "text.document"
        case .shrink: return "photo.badge.arrow.down"
        case .video: return "film"
        }
    }
    var types: [UTType] {
        switch self {
        case .fromImages, .shrink: return [.image]
        case .merge: return [.pdf, .image]
        case .wordToPDF: return [UTType(filenameExtension: "docx") ?? .data]
        case .video: return [.movie]
        default: return [.pdf]
        }
    }
    static func matching(_ url: URL) -> [Tool] {
        guard let type = UTType(filenameExtension: url.pathExtension) else { return [] }
        return allCases.filter { tool in tool.types.contains { type.conforms(to: $0) } }
    }
}

struct Route: Hashable {
    let tool: Tool
    var file: URL? = nil
}

struct HomeView: View {
    @AppStorage("seenGuide") private var seenGuide = false
    @State private var showGuide = false
    @State private var path: [Route] = []
    @State private var picking = false
    @State private var inHand: URL?
    @State private var error: String?

    var body: some View {
        NavigationStack(path: $path) {
            ZStack {
                CuttingMat()
                ScrollView {
                    VStack(alignment: .leading, spacing: 18) {
                        handCard
                        section("וידאו", [.video])
                        section("PDF", [.sign, .merge, .compress, .split, .fromImages, .toImages, .wordToPDF, .pdfToWord, .shrink])
                        Text("בחינם, בלי הגבלה, בלי הרשמה, בלי פרסומות. מיזם חסד, בלי כוונת רווח.\nהקבצים נשארים בטלפון.\nמיזם הכלים של גילעד רחמים")
                            .font(.footnote).foregroundStyle(.secondary)
                        Link("מדיניות פרטיות", destination: URL(string: "https://hakelim.com/kelim/pratiut/")!)
                            .font(.footnote)
                    }
                    .padding()
                }
            }
            .navigationTitle("עורך PDF ווידאו")
            .toolbar {
                Button { showGuide = true } label: { Image(systemName: "questionmark.circle") }
                    .accessibilityLabel("הדרכה")
            }
            .navigationDestination(for: Route.self) { route in
                switch route.tool {
                case .sign: SignView(initial: route.file)
                case .video: VideoView(initial: route.file)
                default: ToolView(tool: route.tool, initial: route.file)
                }
            }
        }
        .fileImporter(isPresented: $picking, allowedContentTypes: [.pdf, .image, .movie, UTType(filenameExtension: "docx") ?? .data]) { result in
            if case .success(let url) = result { take(url) }
        }
        .onOpenURL { take($0) }
        .fullScreenCover(isPresented: $showGuide) {
            GuideView { seenGuide = true; showGuide = false }
                .environment(\.layoutDirection, .rightToLeft)
        }
        .onAppear { if !seenGuide && !SelfTest.active { showGuide = true } }
        #if DEBUG
        // בדיקות בלבד: קובץ שנכנס לאפליקציה, כמו שיתוף מווטסאפ
        .task { if inHand == nil, let sample = testSamples.first { take(sample) } }
        #endif
        .alert(error ?? "", isPresented: Binding(get: { error != nil }, set: { if !$0 { error = nil } })) {
            Button("הבנתי", role: .cancel) {}
        }
    }

    private func take(_ url: URL) {
        do {
            path = []
            inHand = try importFile(url)
        } catch {
            self.error = error.localizedDescription
        }
    }

    private var handCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            if let file = inHand {
                HStack {
                    Text(file.lastPathComponent).font(.headline).lineLimit(1)
                    Spacer()
                    Button("סגור") { inHand = nil }
                }
                Text("מה לעשות איתו?").foregroundStyle(.secondary)
                ForEach(Tool.matching(file)) { tool in
                    NavigationLink(value: Route(tool: tool, file: file)) {
                        Label(tool.title, systemImage: tool.icon)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .buttonStyle(.bordered)
                }
                if Tool.matching(file).isEmpty { Text("סוג הקובץ הזה לא נתמך") }
            } else {
                Text("מה יש לכם ביד?").font(.title2.bold())
                Text("בוחרים קובץ, ומקבלים רק את מה שאפשר לעשות איתו.").foregroundStyle(.secondary)
                Button { picking = true } label: {
                    Label("פתיחת קובץ", systemImage: "folder")
                        .font(.headline).frame(maxWidth: .infinity).padding(.vertical, 6)
                }
                .buttonStyle(.borderedProminent)
                .foregroundStyle(.black)
            }
        }
        .padding()
        .background(Theme.card, in: RoundedRectangle(cornerRadius: 14))
        .overlay(RoundedRectangle(cornerRadius: 14).strokeBorder(Theme.lime, style: StrokeStyle(lineWidth: 2, dash: [8, 6])))
    }

    private func section(_ title: String, _ tools: [Tool]) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title).font(.headline).foregroundStyle(Theme.lime)
            LazyVGrid(columns: [GridItem(.adaptive(minimum: tools.count == 1 ? 300 : 150), spacing: 10)], spacing: 10) {
                ForEach(tools) { tool in
                    NavigationLink(value: Route(tool: tool)) {
                        VStack(alignment: .leading, spacing: 6) {
                            Image(systemName: tool.icon).font(.title2).foregroundStyle(Theme.lime)
                            Text(tool.title).font(.subheadline.bold()).foregroundStyle(.white)
                            Text(tool.hint).font(.caption).foregroundStyle(Color(white: 0.7))
                        }
                        .multilineTextAlignment(.leading)
                        .frame(maxWidth: .infinity, minHeight: 92, alignment: .topLeading)
                        .padding(12)
                        .background(Theme.card, in: RoundedRectangle(cornerRadius: 12))
                    }
                }
            }
        }
    }
}

struct GuideView: View {
    let done: () -> Void
    @State private var page = 0
    private let pages = [
        ("scissors", "PDF ווידאו במקום אחד", "חתימה, מיזוג, כיווץ, פיצול, המרות ועריכת סרטונים. בחינם ובלי פרסומות."),
        ("folder", "מתחילים מהקובץ", "לוחצים על \"פתיחת קובץ\", או משתפים אותו לכאן מווטסאפ ומהמייל."),
        ("lock.shield", "הכול נשאר בטלפון", "שום קובץ לא עולה לשום שרת. הרשאה למצלמה תתבקש רק אם תסרקו מסמך.")
    ]
    var body: some View {
        ZStack {
            CuttingMat()
            VStack {
                HStack { Spacer(); Button("דלג", action: done) }
                TabView(selection: $page) {
                    ForEach(pages.indices, id: \.self) { i in
                        VStack(spacing: 18) {
                            Image(systemName: pages[i].0).font(.system(size: 80)).foregroundStyle(Theme.lime)
                            Text(pages[i].1).font(.title.bold())
                            Text(pages[i].2).font(.body).foregroundStyle(.secondary)
                        }
                        .multilineTextAlignment(.center)
                        .padding()
                        .tag(i)
                    }
                }
                .tabViewStyle(.page)
                Button { if page < pages.count - 1 { withAnimation { page += 1 } } else { done() } } label: {
                    Text(page < pages.count - 1 ? "הבא" : "מתחילים").font(.headline).frame(maxWidth: .infinity).padding(.vertical, 6)
                }
                .buttonStyle(.borderedProminent)
                .foregroundStyle(.black)
            }
            .padding()
        }
    }
}
