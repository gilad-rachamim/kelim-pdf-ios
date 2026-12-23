import SwiftUI
import AVKit
import PhotosUI

struct Movie: Transferable {
    let url: URL
    static var transferRepresentation: some TransferRepresentation {
        FileRepresentation(contentType: .movie) { movie in
            SentTransferredFile(movie.url)
        } importing: { received in
            Movie(url: try importFile(received.file))
        }
    }
}

struct VideoView: View {
    var initial: URL?

    @State private var clips: [Clip] = []
    @State private var current: UUID?
    @State private var player = AVPlayer()
    @State private var settings = VideoSettings()
    @State private var picking = false
    @State private var photos: [PhotosPickerItem] = []
    @State private var busy = false
    @State private var progress: Float = 0
    @State private var result: URL?
    @State private var error: String?

    var body: some View {
        Form {
            Section {
                if !clips.isEmpty {
                    VideoPlayer(player: player).frame(height: 240)
                        .environment(\.layoutDirection, .leftToRight)
                }
                ForEach(clips) { clip in
                    Button { show(clip) } label: {
                        HStack {
                            Image(systemName: current == clip.id ? "checkmark.circle.fill" : "film")
                            Text(clip.url.lastPathComponent).lineLimit(1)
                            Spacer()
                            Text("\(time(clip.end - clip.start))").foregroundStyle(.secondary)
                        }
                    }
                }
                .onDelete { clips.remove(atOffsets: $0); result = nil }
                .onMove { clips.move(fromOffsets: $0, toOffset: $1); result = nil }
                PhotosPicker(selection: $photos, maxSelectionCount: 10, matching: .videos) {
                    Label(clips.isEmpty ? "בחירת סרטון מהגלריה" : "הוספת סרטון (חיבור)", systemImage: "plus")
                }
                Button { picking = true } label: { Label("מהקבצים", systemImage: "folder") }
            } footer: {
                if clips.count > 1 { Text("הסרטונים יחוברו לפי הסדר. לחיצה ארוכה וגרירה משנה את הסדר.") }
            }

            if let i = clips.firstIndex(where: { $0.id == current }) {
                Section("חיתוך: \(time(clips[i].start)) עד \(time(clips[i].end))") {
                    Slider(value: $clips[i].start, in: 0...clips[i].duration) { Text("התחלה") }
                        .onChange(of: clips[i].start) { _, v in
                            if v > clips[i].end - 0.3 { clips[i].start = max(0, clips[i].end - 0.3) }
                            seek(clips[i].start)
                        }
                    Slider(value: $clips[i].end, in: 0...clips[i].duration) { Text("סוף") }
                        .onChange(of: clips[i].end) { _, v in
                            if v < clips[i].start + 0.3 { clips[i].end = min(clips[i].duration, clips[i].start + 0.3) }
                            seek(clips[i].end)
                        }
                    HStack {
                        Button("להתחיל כאן") { clips[i].start = min(player.currentTime().seconds, clips[i].end - 0.3) }
                        Spacer()
                        Button("לסיים כאן") { clips[i].end = max(player.currentTime().seconds, clips[i].start + 0.3) }
                    }
                    .buttonStyle(.bordered)
                }
            }

            if !clips.isEmpty {
                Section("מסגרת") {
                    Button { settings.turns = (settings.turns + 1) % 4 } label: {
                        Label("סיבוב ברבע (\(settings.turns * 90)°)", systemImage: "rotate.right")
                    }
                    Picker("יחס מסך", selection: $settings.aspect) {
                        ForEach(Aspect.allCases) { Text($0.rawValue).tag($0) }
                    }
                    if settings.aspect != .source {
                        Toggle("למלא את המסך (חותך שוליים)", isOn: $settings.fill)
                    }
                }
                Section("טקסט") {
                    TextField("כותרת על הסרטון", text: $settings.text)
                    if !settings.text.isEmpty { Toggle("למעלה", isOn: $settings.textTop) }
                }
                Section("מהירות וקול") {
                    Picker("מהירות", selection: $settings.speed) {
                        ForEach([0.5, 1.0, 1.5, 2.0], id: \.self) { Text("\($0.formatted())×").tag($0) }
                    }
                    .pickerStyle(.segmented)
                    Toggle("להשתיק", isOn: $settings.mute).disabled(settings.audioOnly)
                    Toggle("לשמור רק את הקול", isOn: $settings.audioOnly)
                }
                Section("גודל") {
                    Picker("איכות", selection: $settings.shortSide) {
                        Text("כמו במקור").tag(0)
                        Text("ברורה (720)").tag(720)
                        Text("קלה (480)").tag(480)
                    }
                    Picker("גודל מרבי", selection: $settings.maxMB) {
                        Text("בלי מגבלה").tag(0)
                        Text("16 מ״ב (ווטסאפ)").tag(16)
                        Text("25 מ״ב (מייל)").tag(25)
                        Text("50 מ״ב").tag(50)
                        Text("100 מ״ב").tag(100)
                    }
                }
                Section {
                    Button { Task { await make() } } label: { Text("יצירת הסרטון").font(.headline) }
                        .disabled(busy)
                    if busy { ProgressView(value: progress) }
                }
            }
            if let error { Text(error).foregroundStyle(.red) }
            if let result { ResultSection(files: [result]).id(result) }
        }
        .navigationTitle("עריכת וידאו")
        .navigationBarTitleDisplayMode(.inline)
        .fileImporter(isPresented: $picking, allowedContentTypes: [.movie], allowsMultipleSelection: true) { r in
            if case .success(let urls) = r {
                Task { for url in urls { if let copy = try? importFile(url) { await add(copy) } } }
            }
        }
        .onChange(of: photos) {
            let items = photos
            if items.isEmpty { return }
            photos = []
            Task {
                for item in items {
                    if let movie = try? await item.loadTransferable(type: Movie.self) { await add(movie.url) }
                    else { error = "לא הצלחתי לטעון את הסרטון" }
                }
            }
        }
        .task { if clips.isEmpty, let initial { await add(initial) } }
        .onDisappear { player.pause() }
    }

    private func time(_ s: Double) -> String {
        String(format: "%d:%04.1f", Int(s) / 60, s.truncatingRemainder(dividingBy: 60))
    }

    private func add(_ url: URL) async {
        do {
            let clip = try await Clip.load(url)
            clips.append(clip)
            result = nil
            error = nil
            show(clip)
        } catch {
            self.error = error.localizedDescription
        }
    }

    private func show(_ clip: Clip) {
        current = clip.id
        player.replaceCurrentItem(with: AVPlayerItem(url: clip.url))
    }

    private func seek(_ s: Double) {
        player.pause()
        player.seek(to: CMTime(seconds: s, preferredTimescale: 600), toleranceBefore: .zero, toleranceAfter: .zero)
    }

    private func make() async {
        busy = true
        progress = 0
        error = nil
        result = nil
        player.pause()
        UIApplication.shared.isIdleTimerDisabled = true
        defer { busy = false; UIApplication.shared.isIdleTimerDisabled = false }
        do {
            result = try await VideoEngine.export(clips, settings) { p in
                Task { @MainActor in progress = p }
            }
        } catch {
            self.error = error.localizedDescription
        }
    }
}
