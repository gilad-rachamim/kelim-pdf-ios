import SwiftUI
import QuickLook
import VisionKit

#if DEBUG
var testSamples: [URL] {
    (ProcessInfo.processInfo.environment["UITEST_SAMPLE"] ?? "").split(separator: "|").map { URL(fileURLWithPath: String($0)) }
}
#endif

/// מעתיק קובץ שנבחר לתיקייה זמנית שלנו
func importFile(_ url: URL) throws -> URL {
    let scoped = url.startAccessingSecurityScopedResource()
    defer { if scoped { url.stopAccessingSecurityScopedResource() } }
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent("in/\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    let target = dir.appendingPathComponent(url.lastPathComponent)
    try FileManager.default.copyItem(at: url, to: target)
    return target
}

/// תוצאה: פס גזירה, תצוגה, שיתוף ושמירה
struct ResultSection: View {
    let files: [URL]
    @State private var preview: URL?
    @State private var cut = false

    var body: some View {
        Section {
            HStack {
                Image(systemName: "scissors")
                    .foregroundStyle(Theme.lime)
                    .frame(maxWidth: .infinity, alignment: cut ? .trailing : .leading)
            }
            .background(Rectangle().fill(Theme.lime.opacity(0.4)).frame(height: 1))
            .onAppear { withAnimation(.easeInOut(duration: 0.9)) { cut = true } }
            .sensoryFeedback(.success, trigger: cut)
            .accessibilityHidden(true)
            ForEach(files, id: \.self) { file in
                Button { preview = file } label: {
                    HStack {
                        Label(file.lastPathComponent, systemImage: "eye")
                        Spacer()
                        Text(sizeText(file)).foregroundStyle(.secondary)
                    }
                }
            }
            ShareLink(items: files) { Label("שמירה או שליחה", systemImage: "square.and.arrow.up") }
                .font(.headline)
        } header: { Text("מוכן") }
        .quickLookPreview($preview)
    }
}

struct Scanner: UIViewControllerRepresentable {
    let done: ([UIImage]) -> Void

    func makeUIViewController(context: Context) -> VNDocumentCameraViewController {
        let vc = VNDocumentCameraViewController()
        vc.delegate = context.coordinator
        return vc
    }
    func updateUIViewController(_ vc: VNDocumentCameraViewController, context: Context) {}
    func makeCoordinator() -> Coordinator { Coordinator(done: done) }

    final class Coordinator: NSObject, VNDocumentCameraViewControllerDelegate {
        let done: ([UIImage]) -> Void
        init(done: @escaping ([UIImage]) -> Void) { self.done = done }
        func documentCameraViewController(_ controller: VNDocumentCameraViewController, didFinishWith scan: VNDocumentCameraScan) {
            done((0..<scan.pageCount).map { scan.imageOfPage(at: $0) })
        }
        func documentCameraViewControllerDidCancel(_ controller: VNDocumentCameraViewController) { done([]) }
        func documentCameraViewController(_ controller: VNDocumentCameraViewController, didFailWithError error: Error) { done([]) }
    }
}
