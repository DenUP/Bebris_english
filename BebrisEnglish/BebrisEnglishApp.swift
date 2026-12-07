import SwiftUI
import UIKit
import AVFoundation
import MediaPlayer
import UniformTypeIdentifiers

struct Lesson: Codable, Identifiable {
    var id: String
    var file: String?
    var position: Double = 0
}

struct CatalogEntry: Codable, Identifiable {
    let index: Int
    let title: String?
    let videoID: String?
    let seconds: Int?
    var id: String { "p:" + String(index) }
    var displayTitle: String { title ?? "Видео №" + String(index) }
    var youtubeURL: URL? {
        guard let videoID = videoID else { return nil }
        return URL(string: "https://www.youtube.com/watch?v=" + videoID +
                   "&list=PLD6SPjEPomaustGSgYNsn3V62BTQeH85X&index=" + String(index))
    }
}

enum CourseCatalog {
    static let count = 1033
    static let entries: [CatalogEntry] = {
        guard let url = Bundle.main.url(forResource: "catalog", withExtension: "json"),
              let data = try? Data(contentsOf: url),
              let entries = try? JSONDecoder().decode([CatalogEntry].self, from: data),
              entries.count == count,
              entries.map({ $0.index }) == Array(1...count) else {
            return (1...count).map { CatalogEntry(index: $0, title: nil, videoID: nil, seconds: nil) }
        }
        return entries
    }()
    static let byID = Dictionary(uniqueKeysWithValues: entries.map { ($0.id, $0) })
    static let complete = entries.allSatisfy { $0.videoID != nil && $0.title != nil }
    static let defaultID = "p:10"
}

struct LibraryState: Codable {
    var lessons = [Lesson]()
    var selected = CourseCatalog.defaultID
    var rate: Float = 1

    mutating func mergeCatalog() {
        let legacy = ["5.1": "p:10", "5.2": "p:11", "6": "p:13"]
        var saved: [String: Lesson] = [:]
        for lesson in lessons {
            if saved[lesson.id] == nil { saved[lesson.id] = lesson }
        }
        for (old, new) in legacy {
            if var lesson = saved[old] {
                if saved[new] == nil || (saved[new]?.file == nil && saved[new]?.position == 0) {
                    lesson.id = new
                    saved[new] = lesson
                    saved.removeValue(forKey: old)
                } else if lesson.file == nil && lesson.position == 0 {
                    saved.removeValue(forKey: old)
                }
                if selected == old && saved[old] == nil { selected = new }
            }
        }
        lessons = CourseCatalog.entries.map { saved.removeValue(forKey: $0.id) ?? Lesson(id: $0.id) }
        lessons.append(contentsOf: saved.values.sorted { $0.id < $1.id })
        if !lessons.contains(where: { $0.id == selected }) { selected = CourseCatalog.defaultID }
    }
}

enum MediaError: LocalizedError {
    case unsupported, invalidURL, download, empty, unavailable
    var errorDescription: String? {
        switch self {
        case .unsupported: return "Не удалось открыть аудиодорожку. Попробуй MP3, M4A или MP4."
        case .invalidURL: return "Нужна разрешённая прямая HTTPS-ссылка на медиафайл, не страница YouTube."
        case .download: return "Не удалось скачать медиафайл."
        case .empty: return "Аудиофайл пуст."
        case .unavailable: return "Сервер недоступен. Проверь адрес и подключение к сети."
        }
    }
}

@MainActor
final class LessonPlayer: NSObject, ObservableObject, AVAudioPlayerDelegate {
    @Published private(set) var library: LibraryState
    @Published private(set) var position: Double = 0
    @Published private(set) var duration: Double = 0
    @Published private(set) var playing = false
    @Published private(set) var busy = false
    @Published var error: String?
    @Published private(set) var markerA: Double?
    @Published private(set) var markerB: Double?
    private var player: AVAudioPlayer?
    private var timer: Timer?
    private var resumeAfterInterruption = false
    private var lastSavedSecond = -1
    private let key = "BebrisEnglish.library.v1"
    @Published private(set) var automaticStatus: String?
    @Published private(set) var videoBusy = false
    @Published private(set) var videoStatus: String?
    @Published private(set) var localVideoURL: URL?
    @Published private(set) var transferFraction: Double?
    @Published private(set) var transferBytes: Int64 = 0
    @Published private(set) var transferStage = ""
    @Published private(set) var transferStarted: Date?
    private var mediaTask: Task<Void, Never>?
    private var mediaToken: UUID?
    private var activeExporter: AVAssetExportSession?

    private func isCurrent(_ token: UUID, lessonID: String) -> Bool {
        mediaToken == token && selected == lessonID && !Task.isCancelled
    }

    private func ensureCurrent(_ token: UUID, lessonID: String) throws {
        guard isCurrent(token, lessonID: lessonID) else { throw CancellationError() }
    }

    func cancelDownload(showMessage: Bool = true) {
        let wasVideo = videoBusy
        let wasBusy = busy || videoBusy
        mediaToken = nil
        mediaTask?.cancel()
        mediaTask = nil
        activeExporter?.cancelExport()
        activeExporter = nil
        busy = false
        videoBusy = false
        transferStarted = nil
        transferFraction = nil
        transferBytes = 0
        transferStage = ""
        if wasBusy && showMessage {
            if wasVideo { videoStatus = "Загрузка отменена." }
            else { automaticStatus = "Загрузка отменена. Сохранённое аудио не изменено." }
        }
    }

    private func startJob(_ action: @escaping @MainActor (UUID, String) async -> Void) {
        cancelDownload(showMessage: false)
        let token = UUID()
        let lessonID = selected
        mediaToken = token
        mediaTask = Task { [weak self] in
            guard let self = self, self.isCurrent(token, lessonID: lessonID) else { return }
            await action(token, lessonID)
            if self.mediaToken == token {
                self.mediaToken = nil
                self.mediaTask = nil
                self.activeExporter = nil
                self.busy = false
                self.videoBusy = false
                self.transferStarted = nil
            }
        }
    }

    private func beginTransfer(video: Bool, stage: String) {
        busy = !video
        videoBusy = video
        transferFraction = nil
        transferBytes = 0
        transferStarted = Date()
        transferStage = stage
    }

    private func updateProgress(_ written: Int64, _ total: Int64, token: UUID, lessonID: String) {
        guard isCurrent(token, lessonID: lessonID) else { return }
        transferStage = "Передача файла на iPhone"
        transferBytes = written
        transferFraction = total > 0 ? min(1, max(0, Double(written) / Double(total))) : nil
    }

    // For cloud HTTPS addresses the last component of the saved base URL is
    // the token. Send it as a header instead of exposing it in request paths.
    private func bridgeRequest(_ url: URL) -> URLRequest {
        guard url.scheme == "https",
              var components = URLComponents(url: url, resolvingAgainstBaseURL: false) else {
            return URLRequest(url: url)
        }
        let parts = url.path.split(separator: "/")
        guard parts.count >= 2,
              String(parts[0]).range(of: "^[A-Za-z0-9_-]{32,}$", options: .regularExpression) != nil else {
            return URLRequest(url: url)
        }
        components.path = "/" + parts.dropFirst().joined(separator: "/")
        guard let endpoint = components.url else { return URLRequest(url: url) }
        var request = URLRequest(url: endpoint)
        request.setValue("Bearer " + String(parts[0]), forHTTPHeaderField: "Authorization")
        return request
    }

    private func checkBridge(_ mediaURL: URL) async throws {
        let healthURL = mediaURL.deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("health")
        let config = URLSessionConfiguration.ephemeral
        let cloud = healthURL.scheme == "https"
        config.timeoutIntervalForRequest = cloud ? 100 : 8
        config.timeoutIntervalForResource = cloud ? 110 : 12
        config.waitsForConnectivity = false
        let session = URLSession(configuration: config)
        defer { session.finishTasksAndInvalidate() }
        var request = bridgeRequest(healthURL)
        request.timeoutInterval = cloud ? 100 : 8
        let (_, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse, http.statusCode == 200,
              http.url?.host?.lowercased() == healthURL.host?.lowercased(),
              http.url?.scheme == healthURL.scheme else { throw MediaError.unavailable }
    }

    private func prepareCloud(_ request: URLRequest, video: Bool, token: UUID, lessonID: String) async throws {
        guard let url = request.url, url.scheme == "https",
              request.value(forHTTPHeaderField: "Authorization") != nil,
              var components = URLComponents(url: url, resolvingAgainstBaseURL: false) else { return }
        components.path = "/prepare" + components.path
        guard let endpoint = components.url else { throw MediaError.download }
        var poll = request
        poll.url = endpoint
        poll.timeoutInterval = 20
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForResource = 25
        config.waitsForConnectivity = false
        config.allowsCellularAccess = request.allowsCellularAccess
        let session = URLSession(configuration: config)
        defer { session.finishTasksAndInvalidate() }
        let deadline = Date().addingTimeInterval(video ? 1500 : 420)
        while Date() < deadline {
            try ensureCurrent(token, lessonID: lessonID)
            let (_, response) = try await session.data(for: poll)
            guard let http = response as? HTTPURLResponse,
                  http.url?.host == endpoint.host, http.url?.scheme == endpoint.scheme else { throw MediaError.download }
            try ensureCurrent(token, lessonID: lessonID)
            switch http.statusCode {
            case 200: return
            case 202:
                transferStage = video ? "Сервер подготавливает видео" : "Сервер подготавливает аудио"
            case 503:
                transferStage = "Сервер занят, ожидаем свободный слот"
            case 502:
                throw NSError(domain: "BebrisCloud", code: 502, userInfo: [NSLocalizedDescriptionKey: "Источник урока недоступен на облачном сервере (502)."])
            default: throw MediaError.download
            }
            try await Task.sleep(nanoseconds: 4_000_000_000)
        }
        throw NSError(domain: "BebrisCloud", code: 408, userInfo: [NSLocalizedDescriptionKey: "Превышено время подготовки урока."])
    }

    private func transfer(_ request: URLRequest, video: Bool, token: UUID, lessonID: String) async throws -> (URL, URLResponse) {
        let config = URLSessionConfiguration.ephemeral
        config.waitsForConnectivity = false
        config.timeoutIntervalForRequest = video ? 180 : 90
        config.timeoutIntervalForResource = video ? 600 : 240
        config.allowsCellularAccess = request.allowsCellularAccess
        let delegate = LessonDownloadDelegate { [weak self] written, total in
            Task { @MainActor in
                self?.updateProgress(written, total, token: token, lessonID: lessonID)
            }
        }
        let session = URLSession(configuration: config, delegate: delegate, delegateQueue: nil)
        defer { session.finishTasksAndInvalidate() }
        let task = session.downloadTask(with: request)
        return try await withTaskCancellationHandler(operation: {
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<(URL, URLResponse), Error>) in
                delegate.start(task: task, continuation: continuation)
            }
        }, onCancel: { delegate.cancel(task: task) })
    }
    private let fm = FileManager.default
    private var folder: URL {
        fm.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Lessons", isDirectory: true)
    }

    override init() {
        if let data = UserDefaults.standard.data(forKey: "BebrisEnglish.library.v1"),
           let value = try? JSONDecoder().decode(LibraryState.self, from: data) {
            library = value
        } else {
            library = LibraryState()
        }
        super.init()
        library.mergeCatalog()
        do {
            try fm.createDirectory(at: folder, withIntermediateDirectories: true)
            var directory = folder
            var values = URLResourceValues()
            values.isExcludedFromBackup = true
            try directory.setResourceValues(values)
            try AVAudioSession.sharedInstance().setCategory(.playback, mode: .spokenAudio)
        } catch { self.error = error.localizedDescription }
        configureCommands()
        NotificationCenter.default.addObserver(self, selector: #selector(interruption(_:)),
            name: AVAudioSession.interruptionNotification, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(routeChanged(_:)),
            name: AVAudioSession.routeChangeNotification, object: nil)
        loadSelected()
        refreshVideo()
        let t = Timer(timeInterval: 0.1, target: self, selector: #selector(tick),
                      userInfo: nil, repeats: true)
        RunLoop.main.add(t, forMode: .common)
        timer = t
    }

    var selected: String { library.selected }
    var currentEntry: CatalogEntry? { CourseCatalog.byID[selected] }
    var currentTitle: String { title(for: selected) }

    private func bridgeURL(_ address: String, video: Bool = false) -> URL? {
        let raw = address.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let base = URL(string: raw), let host = base.host?.lowercased(),
              base.user == nil, base.password == nil, base.query == nil, base.fragment == nil,
              let videoID = currentEntry?.videoID,
              videoID.range(of: "^[A-Za-z0-9_-]{11}$", options: .regularExpression) != nil,
              !isYouTube(host),
              base.scheme == "https" || (base.scheme == "http" && (host.hasSuffix(".local") || host == "localhost")) else { return nil }
        return base.appendingPathComponent(video ? "video" : "audio")
            .appendingPathComponent(videoID + (video ? ".mp4" : ".mp3"))
    }

    func startAutomatic(address: String, audio: Bool, video: Bool) {
        startJob { [weak self] token, lessonID in
            guard let self = self else { return }
            if audio, !self.ready, self.currentEntry != nil {
                if let url = self.bridgeURL(address) {
                    await self.download(url.absoluteString, automatic: true, token: token, lessonID: lessonID)
                } else {
                    self.automaticStatus = "Настрой адрес личного сервера загрузки."
                }
            }
            guard self.isCurrent(token, lessonID: lessonID) else { return }
            if video, self.ready, self.localVideoURL == nil, !address.isEmpty {
                await self.downloadVideo(address: address, token: token, lessonID: lessonID)
            }
        }
    }

    func startVideo(address: String) {
        startJob { [weak self] token, lessonID in
            await self?.downloadVideo(address: address, token: token, lessonID: lessonID)
        }
    }

    func startDirectDownload(_ raw: String) {
        startJob { [weak self] token, lessonID in
            await self?.download(raw, token: token, lessonID: lessonID)
        }
    }

    func startImport(_ url: URL) {
        startJob { [weak self] token, lessonID in
            await self?.importFile(url, token: token, lessonID: lessonID)
        }
    }

    private var videoFile: URL? {
        guard let id = currentEntry?.videoID,
              id.range(of: "^[A-Za-z0-9_-]{11}$", options: .regularExpression) != nil else { return nil }
        return folder.appendingPathComponent(id + ".video.mp4")
    }

    private func refreshVideo() {
        localVideoURL = videoFile.flatMap { fm.fileExists(atPath: $0.path) ? $0 : nil }
        videoStatus = nil
    }

    private func downloadVideo(address: String, token: UUID, lessonID: String) async {
        guard isCurrent(token, lessonID: lessonID), ready, localVideoURL == nil,
              let destination = videoFile else { return }
        guard let url = bridgeURL(address, video: true) else {
            videoStatus = "Укажи адрес сервера в настройках автозагрузки."
            return
        }
        beginTransfer(video: true, stage: "Проверка соединения с сервером")
        videoStatus = nil
        do {
            try await checkBridge(url)
            try ensureCurrent(token, lessonID: lessonID)
            transferStage = "Сервер скачивает и подготавливает видео"
            var request = bridgeRequest(url)
            request.timeoutInterval = 180
            request.allowsCellularAccess = false
            try await prepareCloud(request, video: true, token: token, lessonID: lessonID)
            transferStage = "Передача видео на iPhone"
            let (temporary, response) = try await transfer(request, video: true, token: token, lessonID: lessonID)
            defer { try? fm.removeItem(at: temporary) }
            guard let http = response as? HTTPURLResponse,
                  (200...299).contains(http.statusCode),
                  http.url?.host?.lowercased() == url.host?.lowercased(),
                  http.url?.scheme == url.scheme,
                  http.mimeType == "video/mp4" else { throw MediaError.download }
            try ensureCurrent(token, lessonID: lessonID)
            guard ready else { return }
            transferStage = "Проверка видео"
            // Validate using a URL with the correct extension.
            let staged = folder.appendingPathComponent(UUID().uuidString + ".video.mp4")
            try fm.moveItem(at: temporary, to: staged)
            defer { try? fm.removeItem(at: staged) }
            let asset = AVURLAsset(url: staged)
            let tracks = try await asset.loadTracks(withMediaType: .video)
            let videoDuration = try await asset.load(.duration).seconds
            guard !tracks.isEmpty, videoDuration.isFinite, videoDuration > 0 else { throw MediaError.unsupported }
            try ensureCurrent(token, lessonID: lessonID)
            guard ready else { return }
            guard abs(videoDuration - duration) <= 2 else {
                videoStatus = "Видео и аудио различаются по длительности. Нельзя надёжно синхронизировать."
                return
            }
            try fm.setAttributes([.protectionKey: FileProtectionType.completeUntilFirstUserAuthentication],
                                 ofItemAtPath: staged.path)
            if fm.fileExists(atPath: destination.path) { try fm.removeItem(at: destination) }
            try fm.moveItem(at: staged, to: destination)
            localVideoURL = destination
            videoStatus = nil
        } catch {
            if isCurrent(token, lessonID: lessonID) {
                videoStatus = "Не удалось скачать видео. " + (error as NSError).localizedDescription
            }
        }
    }

    func removeVideo() {
        guard !videoBusy, let url = localVideoURL else { return }
        do { try fm.removeItem(at: url); refreshVideo() }
        catch { self.error = error.localizedDescription }
    }

    func title(for id: String) -> String { CourseCatalog.byID[id]?.displayTitle ?? "Урок " + id }
    var rate: Float { library.rate }
    var ready: Bool { player != nil }
    func available(_ lesson: Lesson) -> Bool {
        guard let file = lesson.file else { return false }
        return fm.fileExists(atPath: folder.appendingPathComponent(file).path)
    }

    func save() {
        if let i = library.lessons.firstIndex(where: { $0.id == selected }) {
            library.lessons[i].position = position
        }
        var persisted = library
        persisted.lessons = library.lessons.filter {
            CourseCatalog.byID[$0.id] == nil || $0.file != nil || $0.position != 0
        }
        if let data = try? JSONEncoder().encode(persisted) {
            UserDefaults.standard.set(data, forKey: key)
        }
    }

    func select(_ id: String) {
        guard id != selected, library.lessons.contains(where: { $0.id == id }) else { return }
        cancelDownload(showMessage: false)
        pause()
        library.selected = id
        automaticStatus = nil
        loadSelected()
        refreshVideo()
        save()
    }

    func addLesson(_ raw: String) {
        let id = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !id.isEmpty, id.count <= 40 else { return }
        if !library.lessons.contains(where: { $0.id == id }) {
            library.lessons.append(Lesson(id: id))
        }
        select(id)
        save()
    }

    private func loadSelected() {
        player?.stop()
        player = nil
        playing = false
        position = 0
        duration = 0
        markerA = nil
        markerB = nil
        lastSavedSecond = -1
        defer { publishNowPlaying() }
        guard let lesson = library.lessons.first(where: { $0.id == selected }),
              available(lesson), let file = lesson.file else { return }
        do {
            let p = try AVAudioPlayer(contentsOf: folder.appendingPathComponent(file))
            guard p.duration.isFinite, p.duration > 0 else { throw MediaError.empty }
            p.delegate = self
            p.enableRate = true
            p.rate = rate
            p.prepareToPlay()
            duration = p.duration
            position = min(max(lesson.position, 0), duration)
            p.currentTime = position
            player = p
        } catch { self.error = error.localizedDescription }
    }

    // AVAudioPlayer is the single source of truth for the on-screen and
    // lock-screen controls. The published values are only a UI snapshot.
    private func refreshPlaybackSnapshot() {
        guard let p = player else { return }
        let actualPlaying = p.isPlaying
        let actualTime = p.currentTime
        // AVAudioPlayer may reset currentTime when playback finishes. Keep the
        // completed position until the user explicitly seeks or plays again.
        if actualTime.isFinite && (actualPlaying || position < duration) {
            let time = min(max(0, actualTime), duration)
            if position != time { position = time }
        }
        if playing != actualPlaying { playing = actualPlaying }
    }

    func synchronizePlaybackState() {
        refreshPlaybackSnapshot()
        save()
        publishNowPlaying()
    }

    func play() {
        guard let p = player else { return }
        refreshPlaybackSnapshot()
        if p.isPlaying {
            publishNowPlaying()
            return
        }
        do {
            try AVAudioSession.sharedInstance().setActive(true)
            if position >= duration - 0.1 { seek(0) }
            p.rate = rate
            playing = p.play()
            refreshPlaybackSnapshot()
            if !playing { error = "Не удалось запустить воспроизведение." }
            publishNowPlaying()
        } catch { self.error = error.localizedDescription }
    }

    func pause() {
        refreshPlaybackSnapshot()
        player?.pause()
        refreshPlaybackSnapshot()
        playing = false
        save()
        publishNowPlaying()
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
    }

    func toggle() {
        refreshPlaybackSnapshot()
        playing ? pause() : play()
    }

    func seek(_ seconds: Double) {
        guard let p = player, seconds.isFinite else { return }
        position = min(max(0, seconds), duration)
        p.currentTime = position
        save()
        publishNowPlaying()
    }

    func skip(_ delta: Double) {
        refreshPlaybackSnapshot()
        seek(position + delta)
    }

    func setRate(_ value: Float) {
        guard [Float(0.75), 1, 1.25, 1.5].contains(value) else { return }
        refreshPlaybackSnapshot()
        library.rate = value
        player?.rate = value
        save()
        publishNowPlaying()
    }

    func markA() {
        guard ready else { return }
        refreshPlaybackSnapshot()
        markerA = position
        markerB = nil
    }
    func markB() {
        refreshPlaybackSnapshot()
        guard let a = markerA, position >= a + 0.5 else {
            error = "Точка B должна быть хотя бы на 0,5 секунды позже A."
            return
        }
        markerB = position
        seek(a)
    }
    func clearLoop() { markerA = nil; markerB = nil }

    @objc private func tick() {
        guard player != nil else { return }
        let wasPlaying = playing
        // Do not skip updates merely because the published flag is stale.
        refreshPlaybackSnapshot()
        if playing, let a = markerA, let b = markerB, position >= b { seek(a) }
        let second = Int(position)
        if second != lastSavedSecond {
            lastSavedSecond = second
            save()
        }
        if playing != wasPlaying { publishNowPlaying() }
    }

    func audioPlayerDidFinishPlaying(_ player: AVAudioPlayer, successfully flag: Bool) {
        guard player === self.player else { return }
        playing = false
        if flag, let a = markerA, markerB != nil {
            seek(a)
            play()
            return
        }
        if flag { position = duration }
        save()
        publishNowPlaying()
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
    }

    @objc private func interruption(_ note: Notification) {
        guard let raw = note.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt,
              let type = AVAudioSession.InterruptionType(rawValue: raw) else { return }
        if type == .began {
            // Preserve the last known intent if the system has already paused
            // the audio before delivering its interruption notification.
            resumeAfterInterruption = playing || player?.isPlaying == true
            refreshPlaybackSnapshot()
            player?.pause()
            playing = false
            save()
            publishNowPlaying()
        } else {
            let options = AVAudioSession.InterruptionOptions(rawValue:
                note.userInfo?[AVAudioSessionInterruptionOptionKey] as? UInt ?? 0)
            let resume = resumeAfterInterruption && options.contains(.shouldResume)
            resumeAfterInterruption = false
            if resume { play() }
        }
    }

    @objc private func routeChanged(_ note: Notification) {
        if let raw = note.userInfo?[AVAudioSessionRouteChangeReasonKey] as? UInt,
           AVAudioSession.RouteChangeReason(rawValue: raw) == .oldDeviceUnavailable, playing {
            pause()
        }
    }

    private func publishNowPlaying() {
        let c = MPRemoteCommandCenter.shared()
        c.playCommand.isEnabled = ready
        c.pauseCommand.isEnabled = ready
        c.togglePlayPauseCommand.isEnabled = ready
        c.skipForwardCommand.isEnabled = ready
        c.skipBackwardCommand.isEnabled = ready
        c.changePlaybackPositionCommand.isEnabled = ready
        guard ready else { MPNowPlayingInfoCenter.default().nowPlayingInfo = nil; return }
        MPNowPlayingInfoCenter.default().nowPlayingInfo = [
            MPMediaItemPropertyTitle: currentTitle,
            MPMediaItemPropertyArtist: "Bebris English",
            MPMediaItemPropertyPlaybackDuration: duration,
            MPNowPlayingInfoPropertyElapsedPlaybackTime: position,
            MPNowPlayingInfoPropertyPlaybackRate: playing ? rate : 0,
            MPNowPlayingInfoPropertyDefaultPlaybackRate: rate,
            MPNowPlayingInfoPropertyMediaType: MPNowPlayingInfoMediaType.audio.rawValue
        ]
    }

    private func configureCommands() {
        let c = MPRemoteCommandCenter.shared()
        c.skipForwardCommand.preferredIntervals = [10]
        c.skipBackwardCommand.preferredIntervals = [10]
        c.playCommand.addTarget { [weak self] _ in
            DispatchQueue.main.async { self?.play() }; return .success
        }
        c.pauseCommand.addTarget { [weak self] _ in
            DispatchQueue.main.async { self?.pause() }; return .success
        }
        c.togglePlayPauseCommand.addTarget { [weak self] _ in
            DispatchQueue.main.async { self?.toggle() }; return .success
        }
        c.skipForwardCommand.addTarget { [weak self] _ in
            DispatchQueue.main.async { self?.skip(10) }; return .success
        }
        c.skipBackwardCommand.addTarget { [weak self] _ in
            DispatchQueue.main.async { self?.skip(-10) }; return .success
        }
        c.changePlaybackPositionCommand.addTarget { [weak self] event in
            guard let e = event as? MPChangePlaybackPositionCommandEvent else { return .commandFailed }
            let time = e.positionTime
            DispatchQueue.main.async { self?.seek(time) }; return .success
        }
    }

    private func importFile(_ url: URL, token: UUID, lessonID: String) async {
        guard isCurrent(token, lessonID: lessonID) else { return }
        beginTransfer(video: false, stage: "Подготовка локального файла")
        automaticStatus = nil
        let access = url.startAccessingSecurityScopedResource()
        defer { if access { url.stopAccessingSecurityScopedResource() } }
        do { try await installMedia(url, token: token, lessonID: lessonID) }
        catch {
            if isCurrent(token, lessonID: lessonID) { automaticStatus = "Не удалось импортировать аудио." }
        }
    }

    // Only direct, authorized HTTPS media URLs or the configured bridge.
    private func download(_ raw: String, automatic: Bool = false, token: UUID, lessonID: String) async {
        guard isCurrent(token, lessonID: lessonID) else { return }
        beginTransfer(video: false, stage: "Проверка соединения")
        automaticStatus = nil
        defer {
            if mediaToken == token { busy = false; transferStarted = nil }
        }
        do {
            guard let url = URL(string: raw.trimmingCharacters(in: .whitespacesAndNewlines)),
                  let host = url.host?.lowercased(), !host.isEmpty, !isYouTube(host),
                  url.scheme == "https" || (automatic && url.scheme == "http" && (host.hasSuffix(".local") || host == "localhost")) else { throw MediaError.invalidURL }
            if automatic { try await checkBridge(url) }
            try ensureCurrent(token, lessonID: lessonID)
            transferStage = automatic ? "Сервер подготавливает аудио" : "Ожидаем ответ источника"
            var request = automatic ? bridgeRequest(url) : URLRequest(url: url)
            request.timeoutInterval = 90
            if automatic { try await prepareCloud(request, video: false, token: token, lessonID: lessonID) }
            transferStage = "Передача аудио на iPhone"
            let (temporary, response) = try await transfer(request, video: false, token: token, lessonID: lessonID)
            defer { try? fm.removeItem(at: temporary) }
            try ensureCurrent(token, lessonID: lessonID)
            guard let http = response as? HTTPURLResponse, (200...299).contains(http.statusCode),
                  let final = http.url, let finalHost = final.host?.lowercased(), !isYouTube(finalHost),
                  final.scheme == "https" || (automatic && final.scheme == "http" && finalHost == host),
                  !automatic || finalHost == host else { throw MediaError.download }
            let ext = URL(fileURLWithPath: response.suggestedFilename ?? "").pathExtension.lowercased()
            let fallback = final.pathExtension.lowercased()
            let supported = ["mp3", "m4a", "aac", "wav", "aiff", "caf", "mp4", "mov", "m4v"]
            let suffix = supported.contains(ext) ? ext : fallback
            guard supported.contains(suffix) else { throw MediaError.unsupported }
            let staged = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString).appendingPathExtension(suffix)
            try fm.moveItem(at: temporary, to: staged)
            defer { try? fm.removeItem(at: staged) }
            transferStage = "Проверка и сохранение аудио"
            try await installMedia(staged, token: token, lessonID: lessonID)
            try ensureCurrent(token, lessonID: lessonID)
            automaticStatus = nil
        } catch {
            if isCurrent(token, lessonID: lessonID) {
                automaticStatus = "Не удалось получить аудио. " + (error as NSError).localizedDescription + " Сохранённые уроки доступны."
            }
        }
    }

    private func isYouTube(_ host: String) -> Bool {
        ["youtube.com", "youtu.be", "googlevideo.com", "youtube-nocookie.com"].contains {
            host == $0 || host.hasSuffix("." + $0)
        }
    }

    private func installMedia(_ source: URL, token: UUID, lessonID: String) async throws {
        try ensureCurrent(token, lessonID: lessonID)
        let ext = source.pathExtension.lowercased()
        let direct = ["mp3", "m4a", "aac", "wav", "aiff", "caf"].contains(ext)
        let filename = UUID().uuidString + "." + (direct ? ext : "m4a")
        let destination = folder.appendingPathComponent(filename)
        var committed = false
        defer { if !committed { try? fm.removeItem(at: destination) } }
        if direct {
            try await Task.detached(priority: .utility) {
                try FileManager.default.copyItem(at: source, to: destination)
            }.value
        } else {
            let asset = AVURLAsset(url: source)
            guard let exporter = AVAssetExportSession(asset: asset, presetName: AVAssetExportPresetAppleM4A),
                  exporter.supportedFileTypes.contains(.m4a) else { throw MediaError.unsupported }
            activeExporter = exporter
            exporter.outputURL = destination
            exporter.outputFileType = .m4a
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
                exporter.exportAsynchronously {
                    if exporter.status == .completed { continuation.resume() }
                    else { continuation.resume(throwing: exporter.error ?? MediaError.unsupported) }
                }
            }
        }
        try ensureCurrent(token, lessonID: lessonID)
        let check = try AVAudioPlayer(contentsOf: destination)
        guard check.duration.isFinite, check.duration > 0 else { throw MediaError.empty }
        try fm.setAttributes([.protectionKey: FileProtectionType.completeUntilFirstUserAuthentication],
                             ofItemAtPath: destination.path)
        try ensureCurrent(token, lessonID: lessonID)
        guard let i = library.lessons.firstIndex(where: { $0.id == lessonID }) else { return }
        pause()
        let old = library.lessons[i].file
        // A replaced audio file may come from a different cut. Drop its old picture.
        if let video = localVideoURL { try fm.removeItem(at: video); refreshVideo() }
        library.lessons[i].file = filename
        library.lessons[i].position = 0
        loadSelected()
        save()
        committed = true
        if let old = old { try? fm.removeItem(at: folder.appendingPathComponent(old)) }
    }

    func removeCurrent() {
        guard let i = library.lessons.firstIndex(where: { $0.id == selected }) else { return }
        cancelDownload(showMessage: false)
        pause()
        if let file = library.lessons[i].file {
            do {
                let url = folder.appendingPathComponent(file)
                if fm.fileExists(atPath: url.path) { try fm.removeItem(at: url) }
            } catch { self.error = error.localizedDescription; return }
        }
        if let video = localVideoURL { try? fm.removeItem(at: video); refreshVideo() }
        library.lessons[i].file = nil
        library.lessons[i].position = 0
        loadSelected()
        save()
    }
}

@main
struct BebrisEnglishApp: App {
    @StateObject private var model = LessonPlayer()
    @Environment(\.scenePhase) private var phase
    var body: some Scene {
        WindowGroup {
            PlayerView(model: model)
                .preferredColorScheme(.dark)
                .onChange(of: phase) { _ in model.synchronizePlaybackState() }
        }
    }
}

private enum PersonalCloud {
    static let base = "https://bebris-english-bridge.onrender.com"
    static var address: String? {
        guard let token = Bundle.main.object(forInfoDictionaryKey: "BebrisBridgeToken") as? String,
              token.range(of: "^[A-Za-z0-9_-]{32,}$", options: .regularExpression) != nil else { return nil }
        return base + "/" + token
    }
}

struct PlayerView: View {
    @ObservedObject var model: LessonPlayer
    @Environment(\.scenePhase) private var scenePhase
    @State private var importing = false
    @State private var newLesson = ""
    @State private var search = ""
    @State private var catalogOpen = false
    @State private var offlineOnly = false
    @AppStorage("BebrisEnglish.autoDownload") private var autoDownloadEnabled = true
    @AppStorage("BebrisEnglish.bridgeAddress") private var manualBridgeAddress = ""
    private var bridgeAddress: String { PersonalCloud.address ?? manualBridgeAddress }
    @State private var draftAddress = ""
    @State private var retryNumber = 0
    @AppStorage("BebrisEnglish.autoVideo") private var autoVideo = false
    @State private var videoVisible = false
    @State private var wantsVideo = false
    @State private var removeVideoConfirmation = false
    @State private var subtitlePreview: SubtitlePreview?
    @StateObject private var mistakes = MistakeStore()
    @State private var mistakesOpen = false
    @State private var mistakeNotice: String?
    @State private var wordReview: MistakeReview?

    private var filteredLessons: [Lesson] {
        let query = search.trimmingCharacters(in: .whitespacesAndNewlines)
        return model.library.lessons.filter { lesson in
            if offlineOnly && !model.available(lesson) { return false }
            guard !query.isEmpty else { return true }
            let index = CourseCatalog.byID[lesson.id].map { String($0.index) } ?? lesson.id
            return index == query || model.title(for: lesson.id).localizedCaseInsensitiveContains(query)
        }
    }
    @State private var sourceURL = ""
    @State private var removeConfirmation = false
    @State private var replaceConfirmation = false
    @State private var pendingDownload = false
    @State private var sliderValue = 0.0
    @State private var scrubbing = false

    private func clock(_ value: Double) -> String {
        let s = Int(max(0, value))
        return String(format: "%d:%02d", s / 60, s % 60)
    }

    private func openCatalog() {
        // Always reveal the active lesson, even after using a search/filter.
        search = ""
        offlineOnly = false
        catalogOpen = true
    }

    private func requestMedia(download: Bool) {
        pendingDownload = download
        if model.ready { replaceConfirmation = true }
        else { beginMedia() }
    }
    private func beginMedia() {
        if pendingDownload {
            let link = sourceURL
            model.startDirectDownload(link)
        } else { importing = true }
    }

    private let playbackRates: [Float] = [0.75, 1.0, 1.25, 1.5]

    var body: some View {
        mediaImportView
        .sheet(item: $subtitlePreview) { preview in
            SubtitlePreviewView(preview: preview, model: model, mistakes: mistakes)
        }
        .confirmationDialog("Удалить только видео? Аудио и позиция сохранятся.", isPresented: $removeVideoConfirmation, titleVisibility: .visible) {
            Button("Удалить видео", role: .destructive) { videoVisible = false; model.removeVideo() }
            Button("Отмена", role: .cancel) {}
        }
        .alert("Не удалось выполнить действие", isPresented: Binding(get: { model.error != nil },
            set: { if !$0 { model.error = nil } })) {
            Button("OK") { model.error = nil }
        } message: { Text(model.error ?? "") }
        .confirmationDialog("Удалить локальный файл? Позиция сбросится.", isPresented: $removeConfirmation, titleVisibility: .visible) {
            Button("Удалить", role: .destructive) { model.removeCurrent() }
            Button("Отмена", role: .cancel) {}
        }
        .confirmationDialog("Заменить аудио урока? Позиция сбросится.", isPresented: $replaceConfirmation, titleVisibility: .visible) {
            Button("Заменить", role: .destructive) { beginMedia() }
            Button("Отмена", role: .cancel) {}
        }
    }

    private var mediaImportView: some View {
        playerNavigation
        .tint(.orange)
        .onAppear {
            draftAddress = manualBridgeAddress
            model.synchronizePlaybackState()
        }
        .onChange(of: scenePhase) { phase in
            // Locking the phone can cancel a drag without a final Slider event.
            // Discard the temporary UI position, never seek to it on return.
            scrubbing = false
            if phase == .active { model.synchronizePlaybackState() }
        }
        .task(id: model.selected + "|" + bridgeAddress + "|" + String(autoDownloadEnabled) + "|" + String(autoVideo) + "|" + String(retryNumber)) {
            model.startAutomatic(address: bridgeAddress, audio: autoDownloadEnabled, video: autoVideo)
        }
        .onChange(of: model.selected) { _ in
            scrubbing = false
            videoVisible = false
            wantsVideo = false
            mistakeNotice = nil
            wordReview = nil
        }
        .onChange(of: model.localVideoURL) { url in
            if url == nil { videoVisible = false }
            else if wantsVideo { videoVisible = true; wantsVideo = false }
        }
        .fileImporter(isPresented: $importing, allowedContentTypes: [.audio, .movie]) { result in
            switch result {
            case .success(let url): model.startImport(url)
            case .failure(let error): model.error = error.localizedDescription
            }
        }
    }

    private var playerNavigation: some View {
        NavigationStack {
            playerScreen
                .navigationTitle("Bebris English")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .navigationBarTrailing) {
                        Button(action: openCatalog) {
                            Text("Все видео").fontWeight(.semibold)
                        }
                        .accessibilityHint("Открыть каталог и перейти к текущему уроку")
                    }
                }
                .navigationDestination(isPresented: $catalogOpen) {
                    catalogView
                }
                .navigationDestination(isPresented: $mistakesOpen) {
                    MistakesView(store: mistakes)
                }
        }
    }

    private var playerScreen: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                playerCard
                SigningStatusView()
                automaticDownloadStatus
                automaticDownloadSettings
                importControl
                if PersonalCloud.address == nil { directDownloadSettings }
                maintenanceControls
            }
            .padding(16)
        }
    }

    private var playerCard: some View {
        VStack(alignment: .leading, spacing: 15) {
            lessonHeader
            videoControls
            if videoVisible, let url = model.localVideoURL, model.ready {
                SynchronizedLessonVideo(model: model, url: url)
                    .id(url)
            }
            playbackProgress
            playbackControls
            loopControls
            loopDescription
            subtitlePreviewButton
            mistakeControls
        }
        .padding(20)
        .background(.thinMaterial, in: RoundedRectangle(cornerRadius: 24))
    }

    private func markMistake() {
        // Second tap cancels only the currently open bookmark, even if playback
        // has moved or the media became unavailable. Older saved mistakes stay.
        if let review = wordReview {
            do {
                try mistakes.remove(review.mark.id)
                wordReview = nil
                mistakeNotice = nil
            } catch {
                model.error = "Не удалось отменить ошибку: " + error.localizedDescription
            }
            return
        }
        guard model.ready else { return }
        model.synchronizePlaybackState()
        let time = model.position
        let videoID = model.currentEntry?.videoID
        let track = videoID.flatMap { try? SubtitleTrack.load(videoID: $0) }
        var cue: MistakeCue?
        if let track = track, let anchor = track.anchor(at: time) {
            cue = MistakeCue(cue: track.cues[anchor.index], match: anchor.active ? .active : .nearest)
        }
        let mark = LessonMistake(lessonID: model.selected, videoID: videoID,
                                 lessonTitle: model.currentTitle, playbackTime: time, cue: cue)
        do {
            try mistakes.add(mark)
            mistakeNotice = "Ошибка сохранена · " + mistakeClock(time)
            wordReview = MistakeReview(mark: mark, track: track)
        } catch {
            mistakeNotice = nil
            model.error = "Не удалось сохранить ошибку: " + error.localizedDescription
        }
    }

    private var mistakeControls: some View {
        VStack(alignment: .leading, spacing: 8) {
            Button(action: markMistake) {
                Label(wordReview == nil ? "Отметить ошибку" : "Отменить ошибку",
                      systemImage: wordReview == nil ? "flag" : "xmark")
                    .frame(maxWidth: .infinity)
            }.buttonStyle(.bordered).disabled(!model.ready && wordReview == nil)
            if let review = wordReview {
                MistakeWordEditor(review: review, store: mistakes) { saved in
                    if saved { mistakeNotice = "Ошибка сохранена · " + mistakeClock(review.mark.playbackTime) }
                    wordReview = nil
                }
                .id(review.id)
                .padding(12)
                .background(Color.secondary.opacity(0.08), in: RoundedRectangle(cornerRadius: 12))
            } else if let notice = mistakeNotice {
                Label(notice, systemImage: "checkmark.circle.fill")
                    .font(.caption).foregroundStyle(.green)
            }
            Button { wordReview = nil; mistakesOpen = true } label: {
                Label("Мои ошибки (\(mistakes.marks.count))", systemImage: "list.bullet")
                    .frame(maxWidth: .infinity)
            }.buttonStyle(.bordered)
        }
    }

    @ViewBuilder
    private var subtitlePreviewButton: some View {
        if let videoID = model.currentEntry?.videoID {
            Button {
                model.synchronizePlaybackState()
                let result = Result { try SubtitleTrack.load(videoID: videoID) }
                subtitlePreview = SubtitlePreview(lessonID: model.selected, title: model.currentTitle, time: model.position,
                                                  hasAudio: model.ready, result: result)
            } label: {
                Label("Субтитры", systemImage: "captions.bubble")
                    .frame(maxWidth: .infinity)
            }.buttonStyle(.bordered)
        }
    }

    @ViewBuilder
    private var lessonHeader: some View {
        Text("Текущий урок").font(.subheadline).foregroundStyle(.secondary)
        Text(model.currentTitle).font(.title2.bold())
        if let entry = model.currentEntry {
            Text("Видео \(entry.index) из \(CourseCatalog.count)" + (entry.seconds.map { " · " + clock(Double($0)) } ?? ""))
                .font(.subheadline).foregroundStyle(.secondary)
        }
        Text("Оранжевый плейлист").foregroundStyle(.secondary)
        Label(model.ready ? "Доступен без интернета" : "Файл ещё не добавлен",
              systemImage: model.ready ? "checkmark.circle.fill" : "arrow.down.circle")
            .foregroundStyle(model.ready ? Color.green : Color.secondary)
    }

    @ViewBuilder
    private var videoControls: some View {
        if model.currentEntry?.videoID != nil {
            if model.localVideoURL != nil, model.ready {
                Button {
                    model.synchronizePlaybackState()
                    videoVisible.toggle()
                } label: {
                    Label(videoVisible ? "Аудио" : "Видео",
                          systemImage: videoVisible ? "headphones" : "video.fill")
                        .frame(maxWidth: .infinity)
                }.buttonStyle(.bordered)
                Text("Видео доступно без интернета").font(.caption).foregroundStyle(.secondary)
            } else if model.videoBusy {
                transferPanel(title: "Загрузка видео")
                Button(wantsVideo ? "Открыть в режиме аудио" : "Показать видео после загрузки") { wantsVideo.toggle() }
                    .font(.caption)
            } else {
                Button {
                    wantsVideo = true
                    model.startVideo(address: bridgeAddress)
                } label: {
                    Label("Скачать видео", systemImage: "video.badge.plus")
                        .frame(maxWidth: .infinity)
                }.buttonStyle(.bordered)
                    .disabled(!model.ready || model.busy)
            }
            if let status = model.videoStatus, model.localVideoURL == nil, !model.videoBusy {
                Text(status).font(.caption).foregroundStyle(.secondary)
            }
        }
    }

    @ViewBuilder
    private var playbackProgress: some View {
        Slider(value: Binding(get: { scrubbing ? sliderValue : model.position },
                              set: { sliderValue = $0 }),
               in: 0...max(1, model.duration),
               onEditingChanged: { editing in
            if editing {
                sliderValue = model.position
                scrubbing = true
            } else if scrubbing {
                model.seek(sliderValue)
                scrubbing = false
            }
        }).disabled(!model.ready)
        HStack {
            Text(clock(scrubbing ? sliderValue : model.position))
            Spacer()
            Text(clock(model.duration))
        }.font(.caption.monospacedDigit()).foregroundStyle(.secondary)
    }

    @ViewBuilder
    private var playbackControls: some View {
        HStack(spacing: 36) {
            Button { model.skip(-10) } label: {
                Image(systemName: "gobackward.10").font(.largeTitle)
            }.accessibilityLabel("Назад на 10 секунд")
            Button { model.toggle() } label: {
                Image(systemName: model.playing ? "pause.circle.fill" : "play.circle.fill")
                    .font(.system(size: 66))
            }.accessibilityLabel(model.playing ? "Пауза" : "Воспроизвести")
            Button { model.skip(10) } label: {
                Image(systemName: "goforward.10").font(.largeTitle)
            }.accessibilityLabel("Вперёд на 10 секунд")
        }.frame(maxWidth: .infinity).disabled(!model.ready)
    }

    @ViewBuilder
    private var loopControls: some View {
        HStack {
            Menu {
                ForEach(playbackRates, id: \.self) { value in
                    Button(String(format: "%.2g×", value)) { model.setRate(value) }
                }
            } label: { Label(String(format: "%.2f×", model.rate), systemImage: "speedometer") }
            Spacer()
            Button("A") { model.markA() }
            Button("B") { model.markB() }.disabled(model.markerA == nil)
            Button { model.clearLoop() } label: { Image(systemName: "repeat").accessibilityLabel("Выключить повтор") }
        }.buttonStyle(.bordered).disabled(!model.ready)
    }

    @ViewBuilder
    private var loopDescription: some View {
        if let a = model.markerA {
            Text("Повтор: " + clock(a) + " – " + (model.markerB.map { clock($0) } ?? "…"))
                .font(.caption).foregroundStyle(.secondary)
        }
    }

    @ViewBuilder
    private var automaticDownloadStatus: some View {
        if model.busy { transferPanel(title: "Загрузка аудио") }
        if let status = model.automaticStatus, !model.busy {
            Text(status).font(.caption).foregroundStyle(.secondary)
        }
        if !model.ready, !bridgeAddress.isEmpty, model.currentEntry != nil {
            Button("Скачать урок автоматически") { retryNumber += 1 }
                .buttonStyle(.borderedProminent).disabled(model.busy || !autoDownloadEnabled)
        }
    }

    private func transferPanel(title: String) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(title).font(.subheadline.bold())
                Spacer()
                Button("Отменить", role: .cancel) {
                    wantsVideo = false
                    model.cancelDownload()
                }
                .font(.subheadline)
            }
            Text(model.transferStage).font(.caption).foregroundStyle(.secondary)
            if let fraction = model.transferFraction {
                ProgressView(value: fraction)
                Text("\(Int(fraction * 100))% · " + ByteCountFormatter.string(fromByteCount: model.transferBytes, countStyle: .file))
                    .font(.caption.monospacedDigit())
            } else {
                ProgressView()
                Text(model.transferBytes > 0
                    ? ByteCountFormatter.string(fromByteCount: model.transferBytes, countStyle: .file)
                    : "Процент появится после начала передачи файла.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            if let started = model.transferStarted {
                TimelineView(.periodic(from: started, by: 1)) { context in
                    Text("Прошло " + clock(max(0, context.date.timeIntervalSince(started))))
                        .font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                }
            }
        }
        .padding(10)
        .background(Color.secondary.opacity(0.10), in: RoundedRectangle(cornerRadius: 12))
    }

    @ViewBuilder
    private var automaticDownloadSettings: some View {
        DisclosureGroup("Настройки автозагрузки") {
            Toggle("Скачивать при открытии урока", isOn: $autoDownloadEnabled)
            Toggle("Также скачивать видео по Wi-Fi", isOn: $autoVideo)
            Text("Видео занимает больше памяти. Аудио остаётся основным режимом.").font(.caption).foregroundStyle(.secondary)
            if PersonalCloud.address != nil {
                Label("Облако настроено", systemImage: "cloud.fill")
                    .font(.caption).foregroundStyle(.secondary)
                Text("Уроки загружаются автоматически. Компьютер не нужен.")
                    .font(.caption).foregroundStyle(.secondary)
            } else {
                DisclosureGroup("Дополнительные настройки подключения") {
                    SecureField("Адрес личного сервера", text: $draftAddress)
                        .textInputAutocapitalization(.never).autocorrectionDisabled()
                        .textFieldStyle(.roundedBorder)
                    Button("Сохранить адрес") {
                        manualBridgeAddress = draftAddress.trimmingCharacters(in: .whitespacesAndNewlines)
                        retryNumber += 1
                    }
                    Text("Для личной облачной сборки выполни setup_cloud.py на Mac.")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
        }
    }

    @ViewBuilder
    private var importControl: some View {
        Button { requestMedia(download: false) } label: {
            Label("Импорт из «Файлов»", systemImage: "folder")
                .frame(maxWidth: .infinity, minHeight: 34)
        }.buttonStyle(.borderedProminent).disabled(model.busy || model.videoBusy)
    }

    @ViewBuilder
    private var directDownloadSettings: some View {
        DisclosureGroup("Скачать по прямой ссылке") {
            TextField("https://…/lesson.mp3", text: $sourceURL)
                .keyboardType(.URL).textInputAutocapitalization(.never).autocorrectionDisabled()
                .textFieldStyle(.roundedBorder)
            Text("Только разрешённая ссылка на сам медиафайл, не на YouTube.")
                .font(.caption).foregroundStyle(.secondary)
            Button("Скачать аудио") { requestMedia(download: true) }
                .disabled(model.busy || model.videoBusy || sourceURL.isEmpty)
        }
    }

    @ViewBuilder
    private var maintenanceControls: some View {
        if !CourseCatalog.complete {
            Text("Каталог пока неполный: неподтверждённые названия обозначены номерами позиций.")
                .font(.caption).foregroundStyle(.secondary)
        }
        if model.localVideoURL != nil {
            Button("Удалить только видео", role: .destructive) { removeVideoConfirmation = true }
                .disabled(model.busy || model.videoBusy)
        }
        if model.ready {
            Button("Удалить аудио текущего урока", role: .destructive) { removeConfirmation = true }
                .disabled(model.busy || model.videoBusy)
        }
    }

    private var catalogView: some View {
        ScrollViewReader { proxy in
            List {
                Toggle("Только скачанные", isOn: $offlineOnly)
                if model.busy || model.videoBusy {
                    Text("Идёт загрузка. Можно выбрать другой урок — текущая загрузка отменится.")
                        .font(.caption).foregroundStyle(.secondary)
                }
                Section("Оранжевый плейлист · \(CourseCatalog.count)") {
                    ForEach(filteredLessons) { lesson in
                        catalogRow(lesson)
                            .id(lesson.id)
                            .listRowBackground(lesson.id == model.selected
                                ? Color.orange.opacity(0.20) : Color.clear)
                    }
                }
                Section("Свой урок") {
                    HStack {
                        TextField("Номер нового урока", text: $newLesson)
                        Button("Добавить") {
                            model.addLesson(newLesson)
                            newLesson = ""
                            catalogOpen = false
                        }
                        .disabled(newLesson.trimmingCharacters(in: .whitespaces).isEmpty)
                    }
                }
            }
            .searchable(text: $search, prompt: "Название или позиция видео")
            .navigationTitle("Все видео")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button {
                        search = ""
                        offlineOnly = false
                        let selected = model.selected
                        Task { @MainActor in
                            try? await Task.sleep(nanoseconds: 150_000_000)
                            guard catalogOpen, selected == model.selected,
                                  search.isEmpty, !offlineOnly else { return }
                            withAnimation { proxy.scrollTo(selected, anchor: .center) }
                        }
                    } label: {
                        Image(systemName: "scope")
                    }
                    .accessibilityLabel("Перейти к текущему уроку")
                }
            }
            .task {
                // Wait for the List to be laid out; do not scroll again on playback ticks.
                let selected = model.selected
                try? await Task.sleep(nanoseconds: 150_000_000)
                guard !Task.isCancelled, catalogOpen, selected == model.selected,
                      search.isEmpty, !offlineOnly else { return }
                proxy.scrollTo(selected, anchor: .center)
            }
        }
    }

    private func catalogRow(_ lesson: Lesson) -> some View {
        let isCurrent = lesson.id == model.selected
        return Button {
            model.select(lesson.id)
            catalogOpen = false
        } label: {
            HStack(spacing: 12) {
                Image(systemName: isCurrent ? "headphones.circle.fill" : "headphones")
                    .font(.title2)
                    .foregroundStyle(isCurrent ? Color.orange : Color.secondary)
                    .frame(width: 32)
                VStack(alignment: .leading, spacing: 4) {
                    Text(model.title(for: lesson.id))
                        .fontWeight(isCurrent ? .semibold : .regular)
                        .foregroundStyle(isCurrent ? Color.orange : Color.primary)
                    if let entry = CourseCatalog.byID[lesson.id] {
                        Text("№\(entry.index)" + (entry.seconds.map { " · " + clock(Double($0)) } ?? ""))
                            .font(.caption).foregroundStyle(.secondary)
                    }
                    if isCurrent {
                        Label("Текущий урок", systemImage: "checkmark.circle.fill")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(Color.orange)
                    }
                    Text(model.available(lesson) ? "Офлайн · " + clock(lesson.position) : "Не загружен")
                        .font(.caption).foregroundStyle(.secondary)
                }
                Spacer(minLength: 0)
                if isCurrent { Image(systemName: "checkmark").foregroundStyle(Color.orange) }
            }
            .padding(.vertical, 7)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isCurrent ? .isSelected : [])
    }

}


// The existing audio player is the only clock and sound source.
// The video file contains no audio; hiding it never changes the lesson position.
private struct SynchronizedLessonVideo: View {
    @ObservedObject var model: LessonPlayer
    let url: URL
    @Environment(\.scenePhase) private var phase
    @State private var picture = AVPlayer()
    @State private var visible = false
    @State private var seekPending = false

    var body: some View {
        SilentVideoSurface(player: picture)
            .aspectRatio(16.0 / 9.0, contentMode: .fit)
            .clipShape(RoundedRectangle(cornerRadius: 10))
            .accessibilityLabel("Видео текущего урока")
            .onAppear {
                picture.isMuted = true
                picture.automaticallyWaitsToMinimizeStalling = false
                picture.replaceCurrentItem(with: AVPlayerItem(url: url))
                visible = true
                synchronize(force: true)
            }
            .onDisappear {
                visible = false
                picture.pause()
                picture.replaceCurrentItem(with: nil)
            }
            .onChange(of: model.position) { _ in synchronize() }
            .onChange(of: model.playing) { _ in synchronize(force: true) }
            .onChange(of: model.rate) { _ in synchronize(force: true) }
            .onChange(of: phase) { _ in synchronize(force: true) }
    }

    private func synchronize(force: Bool = false) {
        guard visible, phase == .active else { picture.pause(); return }
        if !model.playing { picture.pause() }
        guard !seekPending else { return }
        let time = picture.currentTime().seconds
        let target = model.position
        guard target.isFinite else { return }
        if force || !time.isFinite || abs(time - target) > (model.playing ? 0.6 : 0.1) {
            seekPending = true
            let tolerance = CMTime(seconds: 0.05, preferredTimescale: 600)
            picture.seek(to: CMTime(seconds: target, preferredTimescale: 600),
                         toleranceBefore: tolerance, toleranceAfter: tolerance) { _ in
                DispatchQueue.main.async {
                    seekPending = false
                    guard visible, phase == .active else { picture.pause(); return }
                    if model.playing { picture.rate = model.rate } else { picture.pause() }
                }
            }
        } else if model.playing && picture.rate != model.rate {
            picture.rate = model.rate
        }
    }
}

private struct SilentVideoSurface: UIViewRepresentable {
    let player: AVPlayer
    final class Surface: UIView {
        override class var layerClass: AnyClass { AVPlayerLayer.self }
    }
    func makeUIView(context: Context) -> Surface {
        let view = Surface()
        view.backgroundColor = .black
        if let layer = view.layer as? AVPlayerLayer {
            layer.player = player
            layer.videoGravity = .resizeAspect
        }
        return view
    }
    func updateUIView(_ uiView: Surface, context: Context) {
        (uiView.layer as? AVPlayerLayer)?.player = player
    }
}


// A per-transfer session reports real received bytes. Its delegate owns the
// temporary file before URLSession removes it. Callbacks arrive serially.
private final class LessonDownloadDelegate: NSObject, URLSessionDownloadDelegate, @unchecked Sendable {
    private let lock = NSLock()
    private var continuation: CheckedContinuation<(URL, URLResponse), Error>?
    private var result: Result<(URL, URLResponse), Error>?
    private var cancelled = false
    private let progress: @Sendable (Int64, Int64) -> Void

    init(progress: @escaping @Sendable (Int64, Int64) -> Void) {
        self.progress = progress
    }

    func start(task: URLSessionDownloadTask,
               continuation: CheckedContinuation<(URL, URLResponse), Error>) {
        lock.lock()
        if cancelled {
            lock.unlock()
            task.cancel()
            continuation.resume(throwing: CancellationError())
            return
        }
        self.continuation = continuation
        task.resume()
        lock.unlock()
    }

    func cancel(task: URLSessionDownloadTask) {
        lock.lock()
        cancelled = true
        let started = continuation != nil
        lock.unlock()
        if started { task.cancel() }
    }

    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask,
                    didWriteData bytesWritten: Int64, totalBytesWritten: Int64,
                    totalBytesExpectedToWrite: Int64) {
        progress(totalBytesWritten, totalBytesExpectedToWrite)
    }

    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask,
                    didFinishDownloadingTo location: URL) {
        do {
            guard let response = downloadTask.response else { throw URLError(.badServerResponse) }
            let target = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            try FileManager.default.moveItem(at: location, to: target)
            result = .success((target, response))
        } catch { result = .failure(error) }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        lock.lock()
        let pending = continuation
        continuation = nil
        lock.unlock()
        guard let pending = pending else { return }
        if let error = error {
            if case .success(let value)? = result { try? FileManager.default.removeItem(at: value.0) }
            pending.resume(throwing: error)
        } else if let result = result {
            pending.resume(with: result)
        } else {
            pending.resume(throwing: URLError(.badServerResponse))
        }
        result = nil
    }
}
