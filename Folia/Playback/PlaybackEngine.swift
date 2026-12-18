import Foundation
import Combine
import AVFoundation

// MARK: - 播放内核
// AVAudioEngine 双 AVAudioPlayerNode 架构：双节点交叉淡入淡出过渡；
// 倍速（AVAudioUnitTimePitch，保音高）、音量、循环 off/all/one、shuffle、队列增删移动跳播、
// 睡眠定时；远程流经 AVAssetReader 解码；断网恢复后 2 秒内自动续播；后台播放 + 远程命令。

@MainActor
final class PlaybackEngine: PlaybackControlling, PlaybackHandoffProviding {

    // MARK: Publishers

    let snapshotPublisher: AnyPublisher<PlaybackSnapshot, Never>
    let queuePublisher: AnyPublisher<[Song], Never>
    let handoffPublisher: AnyPublisher<PlaybackHandoff?, Never>
    private let snapshotSubject = CurrentValueSubject<PlaybackSnapshot, Never>(.init())
    private let queueSubject = CurrentValueSubject<[Song], Never>([])
    private let handoffSubject = CurrentValueSubject<PlaybackHandoff?, Never>(nil)

    var snapshot: PlaybackSnapshot { snapshotSubject.value }
    var handoff: PlaybackHandoff? { handoffSubject.value }
    var queue: [Song] { playbackQueue.songs }
    var currentIndex: Int { playbackQueue.currentIndex }

    var repeatMode: RepeatMode {
        get { playbackQueue.repeatMode }
        set { playbackQueue.repeatMode = newValue }
    }
    var shuffleEnabled: Bool {
        get { playbackQueue.shuffleEnabled }
        set { playbackQueue.shuffleEnabled = newValue }
    }
    var rate: Float {
        get { _rate }
        set { _rate = Self.clampRate(newValue); applyRate() }
    }
    var volume: Float {
        get { _volume }
        set {
            _volume = Self.clamp01(newValue)
            applyVolume()
            if isExternalRoute {
                Task { await externalPlayer?.setVolume(_volume) }
            }
        }
    }
    var crossfadeDuration: Double {
        get { _crossfadeDuration }
        set { _crossfadeDuration = CrossfadeCurve.clampCrossfade(seconds: newValue) }
    }
    var preferredQuality: AudioQuality = .high320

    // MARK: 内部状态

    private var playbackQueue: PlaybackQueue!
    private var _rate: Float = 1.0
    private var _volume: Float = 1.0
    private var _crossfadeDuration: Double = 0
    private var currentSong: Song?
    private var isPlaying = false
    private var isBuffering = false
    private var positionSec: Double = 0
    private var durationSec: Double = 0

    private let engine = AVAudioEngine()
    private var equalizer: AudioEqualizer!
    private var deckA: Deck!
    private var deckB: Deck!
    private var activeIsA = true
    private var activeDeck: Deck { activeIsA ? deckA : deckB }
    private var inactiveDeck: Deck { activeIsA ? deckB : deckA }

    private let session = PlaybackSession()
    private let remoteControls = PlaybackRemoteControls()
    private var analysis: AudioAnalysisProvider?
    private var activityManager: AnyObject?

    private var positionTimer: Timer?
    private var crossfadeTimer: Timer?
    private var sleepTimer: DispatchSourceTimer?
    private var sleepDeadline: Date?
    private var loadTask: Task<Void, Never>?
    private var networkRetryTask: Task<Void, Never>?
    private var failureAttempt = 0
    private var failureRetryTask: Task<Void, Never>?
    private var externalPlayer: ExternalPlaybackDriving?
    private var externalPollTask: Task<Void, Never>?
    private var externalSongUid: String?
    private var cancellables = Set<AnyCancellable>()

    /// 当前是否走外部播放路线。
    private var isExternalRoute: Bool { externalPlayer != nil }

    // MARK: 初始化

    init() {
        snapshotPublisher = snapshotSubject.eraseToAnyPublisher()
        queuePublisher = queueSubject.eraseToAnyPublisher()
        handoffPublisher = handoffSubject.eraseToAnyPublisher()
        playbackQueue = PlaybackQueue()
        buildGraph()
        session.configure()
        bindSession()
        installRemoteControls()
        if #available(iOS 16.2, *) {
            activityManager = PlaybackActivityManager()
        }
        AppEnvironment.shared.settings.changePublisher
            .filter { $0 == AppSettings.sleepTimerMinutes.name }
            .sink { [weak self] _ in self?.rescheduleSleepTimer() }
            .store(in: &cancellables)
        AppEnvironment.shared.settings.changePublisher
            .filter { $0 == AudioEQ.settingsKey }
            .sink { [weak self] _ in self?.applyEqualizer() }
            .store(in: &cancellables)
    }

    /// 把当前完整 EQ/效果设置写入链节点（changePublisher 即时重配）。
    private func applyEqualizer() {
        let settings = AppEnvironment.shared.settings.value(PlaybackSettingsKeys.eqSettings)
        equalizer.apply(settings)
    }

    /// Bootstrap 装配分析提供者。
    func attach(analysis: AudioAnalysisProvider) {
        self.analysis = analysis
    }

    // MARK: 图结构

    private final class Deck {
        let node: AVAudioPlayerNode
        let pitch: AVAudioUnitTimePitch
        var file: AVAudioFile?
        var decoder: RemoteStreamDecoder?
        var scheduledFrames: AVAudioFramePosition = 0
        var currentSong: Song?
        var isLocal = false
        var resourceLoaderDelegate: AnyObject?

        init(engine: AVAudioEngine) {
            node = AVAudioPlayerNode()
            pitch = AVAudioUnitTimePitch()
            engine.attach(node)
            engine.attach(pitch)
            engine.connect(node, to: pitch, format: nil)
        }
    }

    private func buildGraph() {
        let sampleRate = engine.outputNode.outputFormat(forBus: 0).sampleRate
        equalizer = AudioEqualizer(sampleRate: sampleRate)
        deckA = Deck(engine: engine)
        deckB = Deck(engine: engine)

        let chain = equalizer.chain
        engine.attach(chain.dynamics)
        engine.attach(chain.reverb)
        engine.attach(equalizer.eqNode)

        // 双节点汇入同一效果链：滤波/染色在样本级（SignalDsp），压缩 → 混响 → 十段 EQ → 主混音。
        engine.connect(deckA.pitch, to: chain.dynamics, format: nil)
        engine.connect(deckB.pitch, to: chain.dynamics, format: nil)
        engine.connect(chain.dynamics, to: chain.reverb, format: nil)
        engine.connect(chain.reverb, to: equalizer.eqNode, format: nil)
        engine.connect(equalizer.eqNode, to: engine.mainMixerNode, format: nil)

        applyEqualizer()
        engine.mainMixerNode.installTap(onBus: 0, bufferSize: 4096, format: nil) { [weak self] buffer, _ in
            guard let self else { return }
            self.analysis?.process(buffer: buffer, position: self.positionSec)
        }
    }

    private func bindSession() {
        session.onInterruptionBegan = { [weak self] in self?.pause() }
        session.onInterruptionEndedShouldResume = { [weak self] in self?.resume() }
        session.onRouteDisconnected = { [weak self] in self?.pause() }
        session.onNetworkSatisfied = { [weak self] in self?.retryAfterNetworkRestore() }
        session.onNetworkUnsatisfied = { [weak self] in
            guard let self else { return }
            self.isBuffering = true
            self.publishSnapshot()
        }
    }

    private func installRemoteControls() {
        remoteControls.install(handlers: RemoteCommandHandlers(
            play: { [weak self] in self?.resume() },
            pause: { [weak self] in self?.pause() },
            toggle: { [weak self] in self?.togglePlayPause() },
            next: { [weak self] in self?.advanceToNext() },
            previous: { [weak self] in self?.goPrevious() },
            seek: { [weak self] in self?.seek(to: $0) }
        ))
    }

    // MARK: PlaybackControlling

    func play(songs: [Song], startAt index: Int) {
        playbackQueue = PlaybackQueue(songs: songs, startAt: index)
        queueSubject.send(playbackQueue.songs)
        loadCurrent(autoplay: true)
    }

    func play(song: Song) {
        playbackQueue = PlaybackQueue(songs: [song], startAt: 0)
        queueSubject.send(playbackQueue.songs)
        loadCurrent(autoplay: true)
    }

    func pause() {
        guard isPlaying else { return }
        isPlaying = false
        if isExternalRoute {
            Task { await externalPlayer?.pause() }
        } else {
            activeDeck.node.pause()
            stopPositionTimer()
        }
        publishSnapshot()
    }

    func resume() {
        guard !isPlaying, currentSong != nil else { return }
        do { try session.activate() } catch {
            FoliaLog.info("Playback", "session activate: \(error.localizedDescription)")
        }
        if isExternalRoute {
            Task { await externalPlayer?.resume() }
        } else {
            ensureEngineRunning()
            activeDeck.node.play()
            startPositionTimer()
        }
        isPlaying = true
        rescheduleSleepTimer()
        publishSnapshot()
    }

    func togglePlayPause() {
        isPlaying ? pause() : resume()
    }

    func seek(to seconds: Double) {
        guard let song = currentSong else { return }
        let target = max(0, min(seconds, durationSec))
        if isExternalRoute {
            Task { await externalPlayer?.seek(to: target) }
            return
        }
        Task { reload(song: song, at: target, autoplay: isPlaying) }
    }

    func next() {
        advanceToNext()
    }

    func previous() {
        goPrevious()
    }

    func appendToQueue(_ songs: [Song]) {
        playbackQueue.append(songs)
        queueSubject.send(playbackQueue.songs)
    }

    func insertNext(_ songs: [Song]) {
        playbackQueue.insertNext(songs)
        queueSubject.send(playbackQueue.songs)
    }

    func removeFromQueue(at index: Int) {
        playbackQueue.remove(at: index)
        queueSubject.send(playbackQueue.songs)
    }

    func moveInQueue(from: Int, to: Int) {
        playbackQueue.move(from: from, to: to)
        queueSubject.send(playbackQueue.songs)
    }

    func clearQueue() {
        playbackQueue.clear()
        queueSubject.send([])
    }

    func jump(to index: Int) {
        guard playbackQueue.songs.indices.contains(index) else { return }
        playbackQueue.jump(to: index)
        Task { reload(song: playbackQueue.songs[index], at: 0, autoplay: isPlaying) }
    }

    // MARK: 队列推进

    private func loadCurrent(autoplay: Bool) {
        guard !playbackQueue.isEmpty else { return }
        let song = playbackQueue.songs[playbackQueue.currentIndex]
        Task { reload(song: song, at: 0, autoplay: autoplay) }
    }

    private func reload(song: Song, at position: Double, autoplay: Bool) {
        loadTask?.cancel()
        loadTask = Task { await performReload(song: song, at: position, autoplay: autoplay) }
    }

    private func performReload(song: Song, at position: Double, autoplay: Bool) async {
        crossfadeTimer?.invalidate()
        handoffSubject.send(nil)
        currentSong = song
        positionSec = position
        isBuffering = true
        publishSnapshot()

        let source = SourceRegistry.shared.activeSource(song.source)
        if let driver = PlaybackExternalRoute.driver(for: source) {
            startExternalRoute(driver: driver, song: song, position: position, autoplay: autoplay)
            return
        }

        // 切到普通音源：停掉残留外部播放器。
        await stopExternalRoute()

        // 缓存命中优先：非 DRM 落盘文件直接本地回放。
        if let cached = SongCacheStore.shared.cachedFileURL(for: song) {
            do {
                try session.activate()
                try loadLocal(on: activeDeck, fileURL: cached, song: song, at: position, autoplay: autoplay)
                RecentPlayHistory.shared.record(song)
                return
            } catch {
                FoliaLog.info("Playback", "cached file unusable: \(error.localizedDescription)")
            }
        }

        do {
            let item = try await AudioStreamResolver.resolve(song: song, quality: preferredQuality)
            try session.activate()
            switch item.kind {
            case .localFile:
                guard let url = item.localFileURL else { throw SourceError(.invalidResponse, "本地文件 URL 缺失") }
                try loadLocal(on: activeDeck, fileURL: url, song: song, at: position, autoplay: autoplay)
            case .remoteStream:
                guard let asset = item.remoteAsset else { throw SourceError(.invalidResponse, "远程资产缺失") }
                try await loadRemote(on: activeDeck, asset: asset, song: song,
                                     durationHint: item.durationHint ?? 0, at: position, autoplay: autoplay,
                                     delegate: item.resourceLoaderDelegate)
                if let stream = item.stream {
                    Task { await SongCacheStore.shared.download(song: song, stream: stream) }
                }
            }
            failureAttempt = 0
            RecentPlayHistory.shared.record(song)
        } catch {
            handleLoadFailure(error: error, song: song, position: position)
        }
    }

    /// 失败处理：按策略重试 / 跳下一首 / 停下，不静默卡死。
    private func handleLoadFailure(error: Error, song: Song, position: Double) {
        let sourceError = error as? SourceError ?? SourceError(.unknown, error.localizedDescription)
        let autoSkip = AppEnvironment.shared.settings.value(PlaybackSettingsKeys.autoSkipUnplayable)
        let decision = PlaybackFailurePolicy.decision(error: sourceError, attempt: failureAttempt,
                                                       autoSkipUnplayable: autoSkip)
        switch decision {
        case .retry(let delay):
            failureAttempt += 1
            isBuffering = true
            publishSnapshot()
            failureRetryTask?.cancel()
            failureRetryTask = Task { [weak self] in
                try? await Task.sleep(nanoseconds: UInt64(delay * 1_000_000_000))
                guard !Task.isCancelled, let self else { return }
                self.reload(song: song, at: position, autoplay: self.isPlaying)
            }
        case .skipNext:
            failureAttempt = 0
            Task { await advance() }
        case .stop:
            failureAttempt = 0
            FoliaLog.info("Playback", "load stopped: \(sourceError.message)")
            isBuffering = false
            isPlaying = false
            publishSnapshot()
        }
    }

    private func advanceToNext() {
        Task { await advance() }
    }

    private func advance() async {
        guard !playbackQueue.isEmpty else { return }

        if playbackQueue.repeatMode == .one {
            if let song = currentSong {
                reload(song: song, at: 0, autoplay: true)
            }
            return
        }

        guard let next = playbackQueue.nextIndex() else {
            pause()
            return
        }
        playbackQueue.jump(to: next)
        queueSubject.send(playbackQueue.songs)
        let song = playbackQueue.songs[next]

        if _crossfadeDuration > 0, !isExternalRoute {
            await crossfade(to: song)
        } else {
            reload(song: song, at: 0, autoplay: true)
        }
    }

    private func goPrevious() {
        if positionSec > 3 {
            seek(to: 0)
            return
        }
        guard let idx = playbackQueue.previousIndex() else { return }
        playbackQueue.jump(to: idx)
        Task { reload(song: playbackQueue.songs[idx], at: 0, autoplay: isPlaying) }
    }

    // MARK: 本地 / 远程装载

    private func loadLocal(on deck: Deck, fileURL: URL, song: Song,
                           at position: Double, autoplay: Bool) throws {
        let file = try AVAudioFile(forReading: fileURL)
        teardownDeck(deck)
        deck.file = file
        deck.isLocal = true
        deck.currentSong = song

        let sampleRate = file.processingFormat.sampleRate
        let startFrame = AVAudioFramePosition(position * sampleRate)
        let frameCount = AVAudioFrameCount(max(0, file.length - startFrame))

        deck.node.stop()
        deck.node.scheduleSegment(
            file,
            startingFrame: startFrame,
            frameCount: frameCount,
            at: nil,
            completionCallbackType: .dataPlayedBack
        ) { [weak self] _ in
            DispatchQueue.main.async { self?.handleItemEnded() }
        }

        applyRate(to: deck)
        applyVolume(to: deck)
        durationSec = Double(file.length) / sampleRate
        positionSec = position
        isBuffering = false

        if autoplay {
            ensureEngineRunning()
            deck.node.play()
            isPlaying = true
            startPositionTimer()
            rescheduleSleepTimer()
        }
        publishSnapshot()
    }

    private func loadRemote(on deck: Deck, asset: AVURLAsset, song: Song,
                            durationHint: Double, at position: Double, autoplay: Bool,
                            delegate: AnyObject? = nil) async throws {
        let decoder = RemoteStreamDecoder(asset: asset, durationHint: durationHint)
        try await decoder.prepare()
        teardownDeck(deck)
        deck.resourceLoaderDelegate = delegate
        deck.decoder = decoder
        deck.isLocal = false
        deck.currentSong = song
        deck.node.stop()
        applyRate(to: deck)
        applyVolume(to: deck)

        durationSec = decoder.duration
        positionSec = position
        isBuffering = false
        pump(deck: deck)

        if autoplay {
            ensureEngineRunning()
            deck.node.play()
            isPlaying = true
            startPositionTimer()
            rescheduleSleepTimer()
        }
        publishSnapshot()
    }

    /// 后台队列逐缓冲喂给远程节点；耗尽后回调主线程推进队列。
    private func pump(deck: Deck) {
        let pumpQueue = DispatchQueue(label: "folia.deck.pump.\(deck === deckA ? "a" : "b")")
        pumpQueue.async { [weak self, weak deck] in
            guard let self, let deck else { return }
            while let buffer = try? deck.decoder?.nextBuffer() {
                self.equalizer.dsp.process(buffer: buffer)
                deck.node.scheduleBuffer(buffer, at: nil, options: [], completionHandler: nil)
                deck.scheduledFrames += AVAudioFramePosition(buffer.frameLength)
            }
            DispatchQueue.main.async { self.handleItemEnded() }
        }
    }

    private func handleItemEnded() {
        guard isPlaying else { return }
        Task { await advance() }
    }

    // MARK: 外部播放路线（ExternalPlaybackDriving）

    private func startExternalRoute(driver: ExternalPlaybackDriving, song: Song,
                                    position: Double, autoplay: Bool) {
        externalPollTask?.cancel()
        externalPlayer = driver
        externalSongUid = song.uid
        currentSong = song
        positionSec = position
        durationSec = 0
        isBuffering = true
        publishSnapshot()

        Task {
            do {
                try await driver.play(song: song, startSec: position)
                if autoplay {
                    try? await session.activate()
                    isPlaying = true
                    rescheduleSleepTimer()
                }
                RecentPlayHistory.shared.record(song)
                isBuffering = false
                publishSnapshot()
            } catch {
                FoliaLog.info("Playback", "external play failed: \(error.localizedDescription)")
                isBuffering = false
                isPlaying = false
                publishSnapshot()
            }
        }

        externalPollTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 500_000_000)
                guard let self, let driver = self.externalPlayer, self.externalSongUid == song.uid else { return }
                guard let status = await driver.status() else { continue }
                let fields = PlaybackExternalRoute.snapshotFields(
                    status: status, song: song,
                    fallbackPosition: self.positionSec, fallbackDuration: self.durationSec
                )
                self.positionSec = fields.positionSec
                self.durationSec = fields.durationSec
                self.isPlaying = fields.isPlaying
                self.publishSnapshot()
                if PlaybackExternalRoute.isEnded(status: status, duration: self.durationSec) {
                    self.externalPollTask?.cancel()
                    await self.advance()
                }
            }
        }
    }

    private func stopExternalRoute() async {
        externalPollTask?.cancel()
        externalPollTask = nil
        if let player = externalPlayer {
            await player.stop()
        }
        externalPlayer = nil
        externalSongUid = nil
    }

    // MARK: 交叉淡入淡出

    private func crossfade(to song: Song) async {
        let targetDeck = inactiveDeck
        currentSong = song
        do {
            let item = try await AudioStreamResolver.resolve(song: song, quality: preferredQuality)
            switch item.kind {
            case .localFile:
                guard let url = item.localFileURL else { throw SourceError(.invalidResponse, "本地文件 URL 缺失") }
                try loadLocal(on: targetDeck, fileURL: url, song: song, at: 0, autoplay: true)
            case .remoteStream:
                guard let asset = item.remoteAsset else { throw SourceError(.invalidResponse, "远程资产缺失") }
                try await loadRemote(on: targetDeck, asset: asset, song: song,
                                     durationHint: item.durationHint ?? 0, at: 0, autoplay: true,
                                     delegate: item.resourceLoaderDelegate)
            }
        } catch {
            FoliaLog.info("Playback", "crossfade load failed: \(error.localizedDescription)")
            handoffSubject.send(nil)
            reload(song: song, at: 0, autoplay: true)
            return
        }

        let active = activeDeck
        let duration = max(0.1, _crossfadeDuration)
        RecentPlayHistory.shared.record(song)
        active.node.volume = 1
        targetDeck.node.volume = 0
        crossfadeTimer?.invalidate()
        let start = Date()

        publishHandoff(song: song, deck: targetDeck, progress: 0)

        crossfadeTimer = Timer.scheduledTimer(withTimeInterval: 0.05, repeats: true) { [weak self] _ in
            guard let self else { return }
            let progress = min(1, Date().timeIntervalSince(start) / duration)
            targetDeck.node.volume = CrossfadeCurve.inGain(progress: Double(progress))
            active.node.volume = CrossfadeCurve.outGain(progress: Double(progress))
            self.publishHandoff(song: song, deck: targetDeck, progress: progress)
            if progress >= 1 {
                self.crossfadeTimer?.invalidate()
                self.teardownDeck(active)
                self.activeIsA = (self.deckA === targetDeck)
                self.handoffSubject.send(nil)
                self.publishSnapshot()
            }
        }
    }

    /// 发布切歌交接状态；progress 与 crossfade 增益曲线同步。
    private func publishHandoff(song: Song, deck: Deck, progress: Double) {
        let clamped = min(1, max(0, progress))
        let handoff = PlaybackHandoff(
            incomingSong: song,
            progress: clamped,
            incomingLyrics: nil,
            incomingTheme: nil,
            incomingCurrentTime: incomingTime(of: deck)
        )
        handoffSubject.send(handoff)
    }

    private func incomingTime(of deck: Deck) -> Double {
        guard let lastTime = deck.node.lastRenderTime,
              let playerTime = deck.node.playerTime(forNodeTime: lastTime) else { return 0 }
        return Double(playerTime.sampleTime) / playerTime.sampleRate / Double(max(0.01, _rate))
    }

    // MARK: 网络恢复 / 中断 / 定时

    private func retryAfterNetworkRestore() {
        guard let song = currentSong, !isPlaying else { return }
        networkRetryTask?.cancel()
        networkRetryTask = Task {
            // 断网恢复后 2 秒内自动续播。
            try? await Task.sleep(nanoseconds: 2_000_000_000)
            reload(song: song, at: positionSec, autoplay: true)
        }
    }

    private func rescheduleSleepTimer() {
        sleepTimer?.cancel()
        sleepTimer = nil
        sleepDeadline = nil
        let minutes = AppEnvironment.shared.settings.value(AppSettings.sleepTimerMinutes)
        guard minutes > 0 else { return }
        sleepDeadline = Date().addingTimeInterval(TimeInterval(minutes) * 60)
        let timer = DispatchSource.makeTimerSource(queue: .main)
        let deadline = DispatchTime.now() + sleepDeadline!.timeIntervalSinceNow
        timer.schedule(deadline: deadline)
        timer.setEventHandler { [weak self] in self?.pause() }
        timer.resume()
        sleepTimer = timer
    }

    // MARK: 位置跟踪

    private func startPositionTimer() {
        stopPositionTimer()
        positionTimer = Timer.scheduledTimer(withTimeInterval: 0.1, repeats: true) { [weak self] _ in
            self?.updatePosition()
        }
    }

    private func stopPositionTimer() {
        positionTimer?.invalidate()
        positionTimer = nil
    }

    private func updatePosition() {
        let deck = activeDeck
        guard deck.node.isPlaying,
              let lastTime = deck.node.lastRenderTime,
              let playerTime = deck.node.playerTime(forNodeTime: lastTime) else { return }
        positionSec = Double(playerTime.sampleTime) / playerTime.sampleRate / Double(max(0.01, _rate))
        publishSnapshot()
    }

    // MARK: 工具

    private func ensureEngineRunning() {
        guard !engine.isRunning else { return }
        do { try engine.start() } catch {
            FoliaLog.info("Playback", "engine start: \(error.localizedDescription)")
        }
    }

    private func teardownDeck(_ deck: Deck) {
        deck.node.stop()
        deck.file = nil
        deck.decoder = nil
        deck.scheduledFrames = 0
        deck.currentSong = nil
        deck.isLocal = false
        deck.resourceLoaderDelegate = nil
    }

    private func applyRate() {
        applyRate(to: deckA)
        applyRate(to: deckB)
    }

    private func applyRate(to deck: Deck) {
        deck.pitch.rate = _rate
        deck.pitch.pitch = 0
    }

    private func applyVolume() {
        applyVolume(to: deckA)
        applyVolume(to: deckB)
    }

    private func applyVolume(to deck: Deck) {
        deck.node.volume = _volume
    }

    private func publishSnapshot() {
        let snapshot = PlaybackSnapshot(
            song: currentSong,
            isPlaying: isPlaying,
            positionSec: positionSec,
            durationSec: durationSec,
            isBuffering: isBuffering
        )
        snapshotSubject.send(snapshot)
        remoteControls.updateNowPlaying(snapshot: snapshot, rate: _rate, artwork: nil)
        if #available(iOS 16.2, *), let song = currentSong {
            (activityManager as? PlaybackActivityManager)?.startOrUpdate(song: song, snapshot: snapshot)
        }
    }

    private static func clampRate(_ value: Float) -> Float {
        min(2, max(0.25, value))
    }

    private static func clamp01(_ value: Float) -> Float {
        min(1, max(0, value))
    }
}
