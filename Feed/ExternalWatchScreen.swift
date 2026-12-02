import AVFoundation
import AVKit
import SwiftUI

@MainActor final class ExternalPlaybackSession: ObservableObject, Identifiable {
    let id = UUID()
    let player: AVPlayer
    let video: ExternalVideo
    private let store: ExternalVideoStore
    @Published var speed: Float = 1
    @Published var duration: Double = 0
    @Published var errorMessage = ""
    @Published private(set) var loading = false
    private var startupTask: Task<Void, Never>?
    private var observer: Any?
    private var endObserver: NSObjectProtocol?
    private var statusObserver: NSKeyValueObservation?
    private var active = false

    init(video: ExternalVideo, store: ExternalVideoStore) {
        self.video = video; self.store = store
        player = AVPlayer(url: video.url)
    }

    func begin() {
        guard startupTask == nil, !active else { return }
        // The session owns preparation, so SwiftUI/fullscreen transitions cannot cancel it.
        startupTask = Task { [weak self] in
            guard let self else { return }
            await self.start()
        }
    }

    func start() async {
        guard !active else { return }; active = true
        loading = true
        errorMessage = ""
        defer { loading = false; startupTask = nil }
        guard let item = player.currentItem else { errorMessage = "Файл недоступен"; return }
        statusObserver = item.observe(\.status, options: [.initial, .new]) { [weak self] item, _ in
            if item.status == .failed { Task { @MainActor [weak self] in self?.errorMessage = "Видео не удалось открыть. Проверь подключение флешки и формат файла." } }
        }
        do {
            let value = try await item.asset.load(.duration).seconds
            let playable = try await item.asset.load(.isPlayable)
            guard active, !Task.isCancelled else { return }
            guard playable, value.isFinite, value > 0 else { errorMessage = "Формат видео не поддерживается iPhone."; return }
            duration = value
            let position = ExternalCatalog.resumeTime(position: store.progress(video)?.position ?? 0, duration: value)
            if position > 0 { await player.seek(to: CMTime(seconds: position, preferredTimescale: 600)) }
            guard active else { return }
            observer = player.addPeriodicTimeObserver(forInterval: CMTime(seconds: 5, preferredTimescale: 600), queue: .main) { [weak self] _ in
                Task { @MainActor [weak self] in self?.saveProgress() }
            }
            endObserver = NotificationCenter.default.addObserver(forName: .AVPlayerItemDidPlayToEndTime, object: item, queue: .main) { [weak self] _ in
                Task { @MainActor [weak self] in if let self { self.store.record(self.video, position: self.duration, duration: self.duration) } }
            }
            player.playImmediately(atRate: speed)
        } catch { if active { errorMessage = "Не удалось прочитать файл с накопителя." } }
    }

    func setSpeed(_ value: Float) {
        speed = value; player.defaultRate = value
        if player.rate != 0 { player.playImmediately(atRate: value) }
    }

    func saveProgress() {
        guard duration > 0 else { return }
        let seconds = player.currentTime().seconds
        if seconds.isFinite { store.record(video, position: seconds, duration: duration) }
    }

    func stop() {
        startupTask?.cancel(); startupTask = nil
        active = false; saveProgress(); player.pause()
        if let observer { player.removeTimeObserver(observer); self.observer = nil }
        if let endObserver { NotificationCenter.default.removeObserver(endObserver); self.endObserver = nil }
        statusObserver = nil
        player.replaceCurrentItem(with: nil)
    }
}

struct ExternalWatchScreen: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var scenePhase
    @ObservedObject private var playback: ExternalPlaybackSession
    let video: ExternalVideo

    init(session: ExternalPlaybackSession) {
        self.video = session.video; self.playback = session
    }

    var body: some View {
        GeometryReader { geometry in
        let landscape = geometry.size.width > geometry.size.height
        VStack(spacing: 0) {
            if !landscape {
            HStack {
                Button { dismiss() } label: { Label("Назад", systemImage: "chevron.left").font(.subheadline.weight(.semibold)) }
                Spacer()
                Menu {
                    ForEach([Float(0.5),0.75,1,1.25,1.5,1.75,2], id: \.self) { speed in
                        Button { playback.setSpeed(speed) } label: { if speed == playback.speed { Label("\(speed, specifier: "%g")×", systemImage: "checkmark") } else { Text("\(speed, specifier: "%g")×") } }
                    }
                } label: { Label("\(playback.speed, specifier: "%g")×", systemImage: "speedometer").font(.subheadline.weight(.semibold)) }
            }.padding(16).foregroundStyle(.white)
            }
            ZStack {
                Color.black
                NativeExternalPlayer(player: playback.player)
                if playback.loading && playback.errorMessage.isEmpty {
                    ProgressView("Открываем видео…").tint(.white).foregroundStyle(.white)
                        .padding(16).background(.black.opacity(0.7), in: RoundedRectangle(cornerRadius: 12))
                        .allowsHitTesting(false)
                }
                if !playback.errorMessage.isEmpty { VStack(spacing: 12) { Image(systemName: "exclamationmark.triangle").font(.largeTitle); Text(playback.errorMessage).multilineTextAlignment(.center); Button("Закрыть") { dismiss() }.buttonStyle(.borderedProminent) }.padding(24).background(.black.opacity(0.9)) }
            }
            if !landscape {
            VStack(alignment: .leading, spacing: 8) {
                Text(video.title).font(.title3.bold()).lineLimit(3)
                HStack(spacing: 8) { Image(systemName: "externaldrive.fill").foregroundStyle(.red); Text("С флешки · офлайн").font(.caption).foregroundStyle(.secondary); Spacer() }
            }.frame(maxWidth: .infinity, alignment: .leading).padding(16)
            }
        }.background(Color.black.ignoresSafeArea())
        .ignoresSafeArea(.container, edges: landscape ? .all : [])
        .overlay(alignment: .top) {
            if landscape {
                Button { dismiss() } label: { Image(systemName: "xmark").frame(width: 44, height: 44).background(.black.opacity(0.55), in: Circle()) }
                    .accessibilityLabel("Закрыть видео")
                    .foregroundStyle(.white).padding(12)
            }
        }
        }
        .onAppear { playback.begin() }
        .statusBarHidden(true)
        .persistentSystemOverlays(.hidden)
        // Native fullscreen can hide this view without closing the watch session.
        .onDisappear { playback.saveProgress() }
        .onChange(of: scenePhase) { phase in if phase == .background { playback.saveProgress(); playback.player.pause() } }
    }
}

private struct NativeExternalPlayer: UIViewControllerRepresentable {
    let player: AVPlayer
    func makeUIViewController(context: Context) -> AVPlayerViewController {
        let controller = AVPlayerViewController(); controller.player = player; controller.showsPlaybackControls = true
        controller.allowsPictureInPicturePlayback = false
        controller.videoGravity = .resizeAspect
        return controller
    }
    func updateUIViewController(_ controller: AVPlayerViewController, context: Context) { if controller.player !== player { controller.player = player } }
}
