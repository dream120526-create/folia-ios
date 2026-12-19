import Foundation
import Combine
import AVFoundation

// MARK: - 播放内核
// AVAudioEngine 双 AVAudioPlayerNode 架构：双节点交叉淡入淡出过渡；
// 倍速（AVAudioUnitTimePitch，保音高）、音量、循环 off/all/one、shuffle、队列增删移动跳播、
// 睡眠定时；远程流经 AVAssetReader 解码；断网恢复后 2 秒内自动续播；后台播放 + 远程命令。

@MainActor
final class PlaybackEngine: PlaybackControlling, PlaybackHandoffProviding, PlaybackAutomixProviding {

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

    // MARK: 智能过渡（automix）设置透传与生效状态

    var transitionEnabled: Bool {
        get { AppEnvironment.shared.settings.value(TransitionSettingsKeys.transitionEnabled) }
        set { AppEnvironment.shared.settings.set(TransitionSettingsKeys.transitionEnabled, newValue) }
    }
    var transitionMode: TransitionMode {
        get { AppEnvironment.shared.settings.value(TransitionSettingsKeys.transitionMode) }
        set { AppEnvironment.shared.settings.set(TransitionSettingsKeys.transitionMode, newValue) }
    }
    var transitionDuration: Double {
        get { AppEnvironment.shared.settings.value(AppSettings.crossfadeSec) }
        set { AppEnvironment.shared.settings.set(AppSettings.crossfadeSec, CrossfadeCurve.clampCrossfade(seconds: newValue)) }
    }
    /// 当前过渡生效状态（UI 标注使用：未启用 / 自动过渡使用中 / 已退回淡化）。
    private(set) var transitionState: AutomixState = .inactive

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

    private var engine = AVAudioEngine()
    /// 双 deck 汇总混音器：AVAudioUnitReverb/EQ 只有单个输入总线（非 AVAudioMixerNode），
    /// 若把 deckA、deckB 先后 connect 到同一个输入总线，后一次会替换掉前一次（Apple 文档：
    /// 目标输入总线已有连接会被中断）。结果 deckA 被静默断开，点播放时 AVAudioPlayerNode.play()
    /// 直接抛 NSException「player started when in a disconnected state」→ SIGABRT。
    /// 必须经多输入总线的 AVAudioMixerNode 分别接入，再汇入混响 → EQ → 主混音。
    private var deckMixer = AVAudioMixerNode()
    private var equalizer: AudioEqualizer!
    private var dspA: SignalDsp!
    private var dspB: SignalDsp!
    private var deckA: Deck!
    private var deckB: Deck!
    private var activeIsA = true
    private var activeDeck: Deck { activeIsA ? deckA : deckB }
    private var inactiveDeck: Deck { activeIsA ? deckB : deckA }

    private let session = PlaybackSession()
    private let remoteControls = PlaybackRemoteControls()
    private var analysis: AudioAnalysisProvider?
    private var activityManager: AnyObject?
    private let automixAnalyzer = AutomixAnalyzer()

    private var positionTimer: Timer?
    private var crossfadeTimer: Timer?
    private var transitionInFlight = false
    private var transitionGeneration = 0
    private var automixWaitTask: Task<Void, Never>?
    private var sleepTimer: DispatchSourceTimer?
    private var sleepDeadline: Date?
    private var loadTask: Task<Void, Never>?
    /// 每次 reload 递增；await 回来发现代次变了（已被切歌/重载/暂停取消）就直接放弃，
    /// 取消不能被当成加载失败去重试旧歌。
    private var loadGeneration: UInt64 = 0
    private var networkRetryTask: Task<Void, Never>?
    private var failureAttempt = 0
    private var failureRetryTask: Task<Void, Never>?
    private var externalPlayer: ExternalPlaybackDriving?
    private var externalPollTask: Task<Void, Never>?
    private var externalPlayTask: Task<Void, Never>?
    private var externalStarting = false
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
        session.configureCategory()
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
        observeEngineConfigurationChanges()
    }

    private var configurationRecoveryTask: Task<Void, Never>?
    private var engineConfigurationCancellable: AnyCancellable?

    private func observeEngineConfigurationChanges() {
        // 路由/硬件采样率变化时 AVAudioEngine 会停机并发出该通知。
        // 订阅绑在当前 engine 实例上；重建音频图后需要重新订阅（在 rebuildAudioGraph 里调用）。
        engineConfigurationCancellable = NotificationCenter.default.publisher(
            for: .AVAudioEngineConfigurationChange, object: engine
        )
        .receive(on: DispatchQueue.main)
        .sink { [weak self] _ in self?.handleEngineConfigurationChange() }
    }

    private func handleEngineConfigurationChange() {
        FoliaLog.info("Playback", "engine configuration changed; running=\(engine.isRunning) playing=\(isPlaying)")
        guard !isExternalRoute, let song = currentSong, isPlaying else { return }
        // 引擎还在跑：这次通知只是格式协商之类的提示，不打断播放。
        if engine.isRunning { return }
        let position = positionSec
        let generation = loadGeneration
        configurationRecoveryTask?.cancel()
        configurationRecoveryTask = Task { [weak self] in
            // 等系统完成本次路由切换。
            try? await Task.sleep(nanoseconds: 250_000_000)
            guard !Task.isCancelled, let self, self.isPlaying,
                  self.currentSong?.uid == song.uid, self.loadGeneration == generation else { return }
            FoliaLog.info("Playback", "recovering after configuration change at \(position)")
            // 先原地重启引擎（不翻转 isPlaying，避免 UI 闪一下暂停）；0.5s 后位置还在走才算恢复成功。
            if self.tryRestartEngineInPlace() {
                try? await Task.sleep(nanoseconds: 500_000_000)
            }
            // 睡眠期间用户暂停/切歌/seek：必须放弃，不能把用户刚点的暂停翻回播放。
            guard !Task.isCancelled, self.isPlaying,
                  self.currentSong?.uid == song.uid, self.loadGeneration == generation else { return }
            if self.engine.isRunning, self.positionSec > position + 0.05 {
                FoliaLog.info("Playback", "engine restarted in place")
                return
            }
            // 原地起不来（硬件格式已变、旧连接可能失效）：重建整张图再按原位置重载。
            FoliaLog.info("Playback", "in-place recovery failed; rebuilding audio graph at \(position)")
            self.rebuildAudioGraph()
            self.reload(song: song, at: position, autoplay: true)
        }
    }

    /// 引擎停机但图还连着时，直接重启引擎并让当前 deck 继续出声。
    private func tryRestartEngineInPlace() -> Bool {
        do {
            try ensureEngineRunning()
            if !activeDeck.node.isPlaying {
                activeDeck.node.play()
            }
            return engine.isRunning
        } catch {
            FoliaLog.info("Playback", "engine restart failed: \(error.localizedDescription)")
            return false
        }
    }

    /// 整张音频图重建（硬件格式变化后旧连接可能失效）：换一个新的 AVAudioEngine 重跑 buildGraph，
    /// 并重新订阅它的配置变化通知。调用方负责 reload 当前曲目。
    private func rebuildAudioGraph() {
        // 先撤掉旧订阅（它持有旧 engine 作 publisher object），再停旧引擎、建新图。
        cancelActiveTransition()
        engineConfigurationCancellable = nil
        engine.stop()
        engine = AVAudioEngine()
        buildGraph()
        observeEngineConfigurationChanges()
    }

    /// 把当前完整 EQ/效果设置写入链节点（changePublisher 即时重配）。
    private func applyEqualizer() {
        let settings = AppEnvironment.shared.settings.value(PlaybackSettingsKeys.eqSettings)
        equalizer.apply(settings)
        // 双 deck 各自独立 SignalDsp：两路 pump 队列并发处理样本时滤波/压缩/wow 状态互不干扰。
        let sampleRate = hardwareSampleRate
        dspA.configure(effects: settings.effects, sampleRate: sampleRate, enabled: settings.enabled)
        dspB.configure(effects: settings.effects, sampleRate: sampleRate, enabled: settings.enabled)
    }

    private func dsp(for deck: Deck) -> SignalDsp {
        deck === deckA ? dspA : dspB
    }

    /// Bootstrap 装配分析提供者。
    func attach(analysis: AudioAnalysisProvider) {
        self.analysis = analysis
    }

    /// 输出节点硬件采样率；音频会话尚未激活或模拟器暂无输出设备时可能为 0，
    /// 此时用 48kHz 兜底配置 EQ/DSP，避免把 0Hz 写进 AVAudioUnitEQ 导致引擎启动失败。
    private var hardwareSampleRate: Double {
        let rate = engine.outputNode.outputFormat(forBus: 0).sampleRate
        return rate > 0 ? rate : 48_000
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
        /// 新曲头段分析结果（automix 拍点/调性/能量规划用）。
        var headAnalysis: SongTempoAnalysis?
        /// 过渡重叠期（仍为 incoming deck）远程曲已播完：切为主 deck 后立即推进。
        var pendingEnd = false
        /// 装载代次：teardown/重新装载时递增；旧的末缓冲/片段完成回调（stop() 也会触发）据此自弃。
        var pumpGeneration = 0
        /// 本地文件从第几帧开始播（seek / reload(at:) 的起点）；playerTime.sampleTime 是相对起点的帧数。
        var startFrameOffset: AVAudioFramePosition = 0

        init(engine: AVAudioEngine) {
            node = AVAudioPlayerNode()
            pitch = AVAudioUnitTimePitch()
            engine.attach(node)
            engine.attach(pitch)
            engine.connect(node, to: pitch, format: nil)
        }
    }

    private func buildGraph() {
        let sampleRate = hardwareSampleRate
        equalizer = AudioEqualizer(sampleRate: sampleRate)
        dspA = SignalDsp()
        dspB = SignalDsp()
        deckA = Deck(engine: engine)
        deckB = Deck(engine: engine)

        let chain = equalizer.chain
        // 每次建图都用新的混音器节点：同一 AVAudioNode 不能挂着旧 engine 再 attach 到新 engine
        // （重建音频图时旧 engine 还持有它）。
        deckMixer = AVAudioMixerNode()
        engine.attach(deckMixer)
        engine.attach(chain.reverb)
        engine.attach(equalizer.eqNode)

        // 双节点先汇入独立多路混音器（各自占一个输入总线，互不覆盖），再统一进效果链：
        // 滤波/染色/压缩在样本级（SignalDsp），混响 → 十段 EQ → 主混音。
        engine.connect(deckA.pitch, to: deckMixer, fromBus: 0, toBus: 0, format: nil)
        engine.connect(deckB.pitch, to: deckMixer, fromBus: 0, toBus: 1, format: nil)
        engine.connect(deckMixer, to: chain.reverb, format: nil)
        engine.connect(chain.reverb, to: equalizer.eqNode, format: nil)
        engine.connect(equalizer.eqNode, to: engine.mainMixerNode, format: nil)

        applyEqualizer()
        engine.mainMixerNode.installTap(onBus: 0, bufferSize: 4096, format: nil) { [weak self] buffer, _ in
            guard let self else { return }
            self.analysis?.process(buffer: buffer, position: self.positionSec)
        }
    }

    private func bindSession() {
        session.onInterruptionBegan = { [weak self] in
            FoliaLog.info("Playback", "interruption began → pause")
            self?.pause()
        }
        session.onInterruptionEndedShouldResume = { [weak self] in
            FoliaLog.info("Playback", "interruption ended (shouldResume) → resume")
            self?.resume()
        }
        session.onRouteDisconnected = { [weak self] in
            FoliaLog.info("Playback", "audio route lost → pause")
            self?.pause()
        }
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
            pause: { [weak self] in
                FoliaLog.info("Playback", "remote pause command → pause")
                self?.pause()
            },
            toggle: { [weak self] in self?.togglePlayPause() },
            next: { [weak self] in self?.advanceToNext() },
            previous: { [weak self] in self?.goPrevious() },
            seek: { [weak self] in self?.seek(to: $0) }
        ))
    }

    // MARK: PlaybackControlling

    func play(songs: [Song], startAt index: Int) {
        let oldRepeat = playbackQueue?.repeatMode ?? .off
        let oldShuffle = playbackQueue?.shuffleEnabled ?? false
        playbackQueue = PlaybackQueue(songs: songs, startAt: index)
        // 换列表/点歌不要重置用户的循环/随机设置（否则开了循环仍会在队尾停）。
        playbackQueue.repeatMode = oldRepeat
        playbackQueue.shuffleEnabled = oldShuffle
        queueSubject.send(playbackQueue.songs)
        loadCurrent(autoplay: true)
    }

    func play(song: Song) {
        let oldRepeat = playbackQueue?.repeatMode ?? .off
        let oldShuffle = playbackQueue?.shuffleEnabled ?? false
        playbackQueue = PlaybackQueue(songs: [song], startAt: 0)
        playbackQueue.repeatMode = oldRepeat
        playbackQueue.shuffleEnabled = oldShuffle
        queueSubject.send(playbackQueue.songs)
        loadCurrent(autoplay: true)
    }

    func pause() {
        FoliaLog.info("Playback", "pause() called isPlaying=\(isPlaying) pos=\(positionSec) engineRunning=\(engine.isRunning) external=\(isExternalRoute)")
        configurationRecoveryTask?.cancel()
        configurationRecoveryTask = nil
        networkRetryTask?.cancel()
        guard isPlaying else { return }
        isPlaying = false
        if isExternalRoute {
            Task { await externalPlayer?.pause() }
        } else {
            // 路由变化后引擎可能已停机；此时 node.pause() 也可能撞上已断开的节点，只在引擎运行且节点确在播放时暂停。
            if engine.isRunning, activeDeck.node.isPlaying {
                activeDeck.node.pause()
            }
            stopPositionTimer()
        }
        publishSnapshot()
    }

    func resume() {
        guard !isPlaying, currentSong != nil else { return }
        if isExternalRoute {
            do { try session.activate() } catch {
                FoliaLog.info("Playback", "session activate: \(error.localizedDescription)")
            }
            externalStarting = true
            Task { await externalPlayer?.resume() }
            isPlaying = true
            rescheduleSleepTimer()
            publishSnapshot()
            return
        }
        do {
            try session.activate()
        } catch {
            FoliaLog.info("Playback", "session activate failed: \(error as NSError) \(error.localizedDescription)")
            publishSnapshot()
            return
        }
        do {
            try ensureEngineRunning()
            activeDeck.node.play()
        } catch {
            // 启动失败时保持暂停态并回报真实原因，绝不在引擎未运行时调用 node.play()（会抛 NSException 崩溃）。
            FoliaLog.info("Playback", "resume failed: \(error as NSError) \(error.localizedDescription)")
            // 配置变化后旧图可能已经失效：重建整张图并按原位重载一次（reload 内部会重试并在失败时收敛为停止）。
            if let song = currentSong {
                FoliaLog.info("Playback", "resume failed → rebuild audio graph and reload")
                rebuildAudioGraph()
                reload(song: song, at: positionSec, autoplay: true)
            }
            publishSnapshot()
            return
        }
        isPlaying = true
        startPositionTimer()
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
        // 切歌/重载时作废尚未触发的失败重试，避免旧曲的重试任务把新曲顶掉。
        failureRetryTask?.cancel()
        networkRetryTask?.cancel()
        configurationRecoveryTask?.cancel()
        // 每首歌的首次失败从 0 计数（不继承上一首的失败次数）。
        failureAttempt = 0
        loadGeneration &+= 1
        let generation = loadGeneration
        loadTask = Task { await performReload(song: song, at: position, autoplay: autoplay, generation: generation) }
    }

    private func performReload(song: Song, at position: Double, autoplay: Bool, generation: UInt64) async {
        guard generation == loadGeneration, !Task.isCancelled else { return }
        cancelActiveTransition()
        // 过渡中被打断（seek / 跳播 / 重载）：停掉残留的另一个 deck 及其已排队缓冲，防止串音与旧回调误推进。
        teardownDeck(inactiveDeck)
        analysis?.reset()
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
        guard generation == loadGeneration, !Task.isCancelled else { return }

        // 缓存命中优先：非 DRM 落盘文件直接本地回放。
        if let cached = SongCacheStore.shared.cachedFileURL(for: song) {
            do {
                try session.activate()
                try loadLocal(on: activeDeck, fileURL: cached, song: song, at: position, autoplay: autoplay)
                analyzeLocalHeadIfNeeded(activeDeck)
                RecentPlayHistory.shared.record(song)
                return
            } catch {
                FoliaLog.info("Playback", "cached file unusable: \(error.localizedDescription)")
            }
        }

        do {
            let item = try await AudioStreamResolver.resolve(song: song, quality: preferredQuality)
            guard generation == loadGeneration, !Task.isCancelled else { return }
            try session.activate()
            switch item.kind {
            case .localFile:
                guard let url = item.localFileURL else { throw SourceError(.invalidResponse, "本地文件 URL 缺失") }
                try loadLocal(on: activeDeck, fileURL: url, song: song, at: position, autoplay: autoplay)
                analyzeLocalHeadIfNeeded(activeDeck)
            case .remoteStream:
                guard let asset = item.remoteAsset else { throw SourceError(.invalidResponse, "远程资产缺失") }
                try await loadRemote(on: activeDeck, asset: asset, song: song,
                                     durationHint: item.durationHint ?? 0, at: position, autoplay: autoplay,
                                     delegate: item.resourceLoaderDelegate)
                guard generation == loadGeneration, !Task.isCancelled else { return }
                if let stream = item.stream {
                    Task { await SongCacheStore.shared.download(song: song, stream: stream) }
                }
            }
            failureAttempt = 0
            RecentPlayHistory.shared.record(song)
        } catch is CancellationError {
            // 取消（切歌/重载/用户操作）不是加载失败：不能进重试，否则旧歌 1 秒后会卷土重来。
            return
        } catch {
            guard generation == loadGeneration, !Task.isCancelled else { return }
            handleLoadFailure(error: error, song: song, position: position, autoplay: autoplay)
        }
    }

    /// 失败处理：按策略重试 / 跳下一首 / 停下，不静默卡死。
    private func handleLoadFailure(error: Error, song: Song, position: Double, autoplay: Bool) {
        let ns = error as NSError
        FoliaLog.info("Playback", "load failure song=\(song.title) domain=\(ns.domain) code=\(ns.code) desc=\(error.localizedDescription) attempt=\(failureAttempt)")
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
            let retryGeneration = loadGeneration
            failureRetryTask = Task { [weak self] in
                try? await Task.sleep(nanoseconds: UInt64(delay * 1_000_000_000))
                guard !Task.isCancelled, let self,
                      self.loadGeneration == retryGeneration, self.currentSong?.uid == song.uid else { return }
                // 保留本次装载的播放意图：首次点播（用户意图是播放）失败重试时，
                // 之前误用 self.isPlaying（此刻仍为 false）会把重试装载成暂停态，表现为「点了没反应」。
                self.reload(song: song, at: position, autoplay: autoplay)
            }
        case .skipNext:
            failureAttempt = 0
            Task { await advance() }
        case .stop:
            failureAttempt = 0
            FoliaLog.info("Playback", "load stopped: \(sourceError.message) domain=\(ns.domain) code=\(ns.code)")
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
            FoliaLog.info("Playback", "queue ended → pause")
            pause()
            return
        }
        // 过渡 in-flight 护栏：已有过渡（装载 / 拍点等待 / 淡入淡出）进行中时忽略新的推进，
        // 避免快速连点下一首或曲末回调与手动切歌重叠，导致双过渡互踩、deck 归属与增益错乱。
        guard !transitionInFlight else { return }
        playbackQueue.jump(to: next)
        queueSubject.send(playbackQueue.songs)
        let song = playbackQueue.songs[next]

        let preference = loadTransitionPreference()
        guard preference.enabled, !isExternalRoute else {
            transitionState = .inactive
            reload(song: song, at: 0, autoplay: true)
            return
        }
        transitionInFlight = true
        transitionGeneration &+= 1
        let generation = transitionGeneration
        if preference.mode == .crossfade {
            _crossfadeDuration = preference.durationSec
            transitionState = .inactive
            await crossfade(to: song, generation: generation)
        } else {
            await automix(to: song, preference: preference, generation: generation)
        }
    }

    /// 作废在途过渡：递增代次（迟到的装载 / 拍点等待醒来后自弃）、失效淡入淡出定时器、清交接状态。
    private func cancelActiveTransition() {
        transitionGeneration &+= 1
        transitionInFlight = false
        transitionState = .inactive
        crossfadeTimer?.invalidate()
        crossfadeTimer = nil
        automixWaitTask?.cancel()
        automixWaitTask = nil
        handoffSubject.send(nil)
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
        guard file.length > 0, sampleRate > 0 else {
            throw SourceError(.invalidResponse, "本地音频文件为空或格式无效")
        }
        // 位置夹在 [0, 文件长度)：越界会让 frameCount=0，调度立即完成 → 被当成「播完」→ 切歌/暂停。
        let startFrame = min(max(0, AVAudioFramePosition(position * sampleRate)), file.length - 1)
        let frameCount = AVAudioFrameCount(file.length - startFrame)
        deck.startFrameOffset = startFrame

        let songUID = song.uid
        let generation = deck.pumpGeneration
        deck.node.stop()
        deck.node.scheduleSegment(
            file,
            startingFrame: startFrame,
            frameCount: frameCount,
            at: nil,
            completionCallbackType: .dataPlayedBack
        ) { [weak self, weak deck] _ in
            DispatchQueue.main.async {
                // 旧装载/过渡被换下后迟到的结束回调自弃：代次、歌曲校验（stop() 也会触发 completionHandler）。
                guard let self, let deck, deck.pumpGeneration == generation,
                      deck.currentSong?.uid == songUID else { return }
                if deck === self.activeDeck {
                    self.handleItemEnded()
                } else {
                    // 过渡重叠期 incoming deck 播完先记下，切为主 deck 后推进（与 pumpDidExhaust 同语义）。
                    deck.pendingEnd = true
                }
            }
        }

        applyRate(to: deck)
        applyVolume(to: deck)
        durationSec = Double(file.length) / sampleRate
        positionSec = position
        isBuffering = false

        if autoplay {
            try ensureEngineRunning()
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
        deck.startFrameOffset = 0
        deck.resourceLoaderDelegate = delegate
        deck.decoder = decoder
        deck.isLocal = false
        deck.currentSong = song
        deck.node.stop()
        applyRate(to: deck)
        applyVolume(to: deck)

        // 收集头段样本（上限 12s）供 automix 分析；截断后剩余缓冲照常喂给节点。
        deck.headAnalysis = analyzeRemoteHead(decoder: decoder)

        durationSec = decoder.duration
        positionSec = position
        isBuffering = false
        pump(deck: deck)

        if autoplay {
            try ensureEngineRunning()
            deck.node.play()
            isPlaying = true
            startPositionTimer()
            rescheduleSleepTimer()
        }
        publishSnapshot()
    }

    /// 后台队列逐缓冲喂给远程节点；末缓冲播完（.dataPlayedBack）回主线程收尾。
    private func pump(deck: Deck) {
        let pumpQueue = DispatchQueue(label: "folia.deck.pump.\(deck === deckA ? "a" : "b")")
        let songUID = deck.currentSong?.uid
        let generation = deck.pumpGeneration
        let deckDsp = self.dsp(for: deck)
        pumpQueue.async { [weak self, weak deck] in
            guard let self, let deck else { return }
            // 留一缓冲：最后一块才能挂 .dataPlayedBack 完成回调（播完才推进，且不依赖泵耗尽时 deck 是否已切为主 deck）。
            var pendingBuffer: AVAudioPCMBuffer?
            var decodeError: Error?
            while true {
                do {
                    guard let buffer = try deck.decoder?.nextBuffer() else { break }
                    deckDsp.process(buffer: buffer)
                    if let previous = pendingBuffer {
                        deck.node.scheduleBuffer(previous, at: nil, options: [], completionHandler: nil)
                        deck.scheduledFrames += AVAudioFramePosition(previous.frameLength)
                    }
                    pendingBuffer = buffer
                } catch {
                    decodeError = error
                    break
                }
            }
            if let decodeError {
                // 解码失败不能当「播完」去 advance——那会在队列尾部直接 pause（用户看到的就是「自动暂停」）。
                DispatchQueue.main.async { [weak self, weak deck] in
                    guard let self, let deck, deck.pumpGeneration == generation,
                          deck.currentSong?.uid == songUID, let song = deck.currentSong else { return }
                    FoliaLog.info("Playback", "remote decode failed: \(decodeError) song=\(song.title)")
                    self.handleLoadFailure(error: decodeError, song: song, position: self.positionSec, autoplay: true)
                }
                return
            }
            if let last = pendingBuffer {
                deck.node.scheduleBuffer(last, at: nil, options: [], completionCallbackType: .dataPlayedBack) { [weak self, weak deck] _ in
                    DispatchQueue.main.async {
                        guard let self, let deck else { return }
                        self.pumpDidExhaust(deck: deck, songUID: songUID, generation: generation)
                    }
                }
                deck.scheduledFrames += AVAudioFramePosition(last.frameLength)
            } else {
                // 一个缓冲都没解出（空流/解码失败）：直接按播完收尾，避免停在缓冲态。
                DispatchQueue.main.async { [weak self, weak deck] in
                    guard let self, let deck else { return }
                    self.pumpDidExhaust(deck: deck, songUID: songUID, generation: generation)
                }
            }
        }
    }

    /// 远程 deck 播完收尾：代次不符（已被 teardown/重载作废，stop() 触发的旧回调）直接丢弃；
    /// 主 deck 立即推进；过渡重叠期的 incoming deck 先记 pendingEnd，切为主 deck 后由 startCrossfadeMix 收尾推进。
    private func pumpDidExhaust(deck: Deck, songUID: String?, generation: Int) {
        guard deck.pumpGeneration == generation, let songUID, deck.currentSong?.uid == songUID else { return }
        if deck === activeDeck {
            handleItemEnded()
        } else {
            deck.pendingEnd = true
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
        externalPlayTask?.cancel()
        externalPlayer = driver
        externalSongUid = song.uid
        currentSong = song
        positionSec = position
        durationSec = 0
        isBuffering = true
        // 起播宽限：MusicKit JS 刚 setQueue/play 时 nowPlayingItem / isPlaying 会短暂停在上一曲或未加载
        // （上游 companionRequests.cjs 的 __foliaStart 状态机就是处理这件事）。
        // 这段期间轮询不能把 isPlaying 写成 false，否则就是「点开始→马上暂停」。
        externalStarting = autoplay
        publishSnapshot()

        let generation = loadGeneration
        let uid = song.uid
        externalPlayTask = Task { [weak self] in
            guard let self else { return }
            do {
                try? session.activate()
                try await driver.play(song: song, startSec: position)
                guard !Task.isCancelled, self.loadGeneration == generation,
                      self.externalSongUid == uid else { return }
                if autoplay {
                    self.isPlaying = true
                    self.rescheduleSleepTimer()
                }
                RecentPlayHistory.shared.record(song)
                self.isBuffering = false
                self.publishSnapshot()
            } catch {
                guard !Task.isCancelled, self.loadGeneration == generation,
                      self.externalSongUid == uid else { return }
                FoliaLog.info("Playback", "external play failed: \(error.localizedDescription)")
                self.externalStarting = false
                self.isBuffering = false
                self.isPlaying = false
                self.publishSnapshot()
            }
        }

        externalPollTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 500_000_000)
                guard let self, let driver = self.externalPlayer, self.externalSongUid == uid else { return }
                guard let status = await driver.status() else { continue }
                let statusSong = status.songId ?? ""
                let belongs = PlaybackExternalRoute.matches(status: status, song: song)
                if self.externalStarting {
                    // 还没落到本曲（nowPlayingItem 为空/还是上一首）或还没开口：保持加载态，不置暂停。
                    if belongs, status.isPlaying {
                        self.externalStarting = false
                        self.isBuffering = false
                        self.isPlaying = true
                        self.publishSnapshot()
                    } else {
                        if status.durationSec > 0 { self.durationSec = status.durationSec }
                        continue
                    }
                }
                // 稳态：这一拍指向别的歌 → 不可信，保持原有状态（不要写 isPlaying=false）。
                if !belongs { continue }
                let fields = PlaybackExternalRoute.snapshotFields(
                    status: status, song: song,
                    fallbackPosition: self.positionSec, fallbackDuration: self.durationSec
                )
                if fields.isPlaying != self.isPlaying {
                    FoliaLog.info("Playback", "external isPlaying \(self.isPlaying) → \(fields.isPlaying) (statusSong=\(statusSong.isEmpty ? "nil" : statusSong) expected=\(song.id) pos=\(status.positionSec) dur=\(status.durationSec))")
                }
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
        externalPlayTask?.cancel()
        externalPlayTask = nil
        externalStarting = false
        if let player = externalPlayer {
            await player.stop()
        }
        externalPlayer = nil
        externalSongUid = nil
    }

    // MARK: 过渡（交叉渐入渐出 / 自动过渡）

    private func loadTransitionPreference() -> TransitionPreference {
        let settings = AppEnvironment.shared.settings
        let enabled = settings.value(TransitionSettingsKeys.transitionEnabled)
        let mode = settings.value(TransitionSettingsKeys.transitionMode)
        let duration = CrossfadeCurve.clampCrossfade(seconds: settings.value(AppSettings.crossfadeSec))
        return TransitionPreference(enabled: enabled, mode: mode, durationSec: duration)
    }

    /// 把新曲装载到目标 deck；返回头段分析结果（本地/远程头段可得时）。
    private func loadIncoming(to target: Deck, song: Song) async throws -> SongTempoAnalysis? {
        currentSong = song
        let item = try await AudioStreamResolver.resolve(song: song, quality: preferredQuality)
        switch item.kind {
        case .localFile:
            guard let url = item.localFileURL else { throw SourceError(.invalidResponse, "本地文件 URL 缺失") }
            try loadLocal(on: target, fileURL: url, song: song, at: 0, autoplay: true)
            let head = analyze(localFile: target.file)
            target.headAnalysis = head
            return head
        case .remoteStream:
            guard let asset = item.remoteAsset else { throw SourceError(.invalidResponse, "远程资产缺失") }
            try await loadRemote(on: target, asset: asset, song: song,
                                 durationHint: item.durationHint ?? 0, at: 0, autoplay: true,
                                 delegate: item.resourceLoaderDelegate)
            return target.headAnalysis
        }
    }

    private func crossfade(to song: Song, generation: Int) async {
        let targetDeck = inactiveDeck
        do {
            _ = try await loadIncoming(to: targetDeck, song: song)
        } catch {
            FoliaLog.info("Playback", "crossfade load failed: \(error.localizedDescription)")
            transitionState = .inactive
            transitionInFlight = false
            handoffSubject.send(nil)
            reload(song: song, at: 0, autoplay: true)
            return
        }
        guard generation == transitionGeneration else {
            // 过渡已被 seek / 重新装载打断：丢弃迟到装载的目标 deck。
            teardownDeck(targetDeck)
            return
        }
        RecentPlayHistory.shared.record(song)
        startCrossfadeMix(active: activeDeck, target: targetDeck, song: song,
                          duration: max(0.1, _crossfadeDuration), restoreTargetPitch: false,
                          generation: generation)
    }

    /// 自动过渡：分析当前曲与新曲，拍点对齐 + 速率匹配；证据不足退回交叉渐入渐出。
    private func automix(to song: Song, preference: TransitionPreference, generation: Int) async {
        let targetDeck = inactiveDeck
        let incoming: SongTempoAnalysis?
        do {
            incoming = try await loadIncoming(to: targetDeck, song: song)
        } catch {
            FoliaLog.info("Playback", "automix load failed: \(error.localizedDescription)")
            transitionState = .inactive
            transitionInFlight = false
            handoffSubject.send(nil)
            reload(song: song, at: 0, autoplay: true)
            return
        }
        guard generation == transitionGeneration else {
            teardownDeck(targetDeck)
            return
        }

        let remaining = max(0, durationSec - positionSec)
        let plan = AutomixPlanner.plan(
            currentBeats: analysis?.recentBeatTimes ?? [],
            currentBpm: analysis?.estimatedBpm,
            currentChroma: activeDeck.headAnalysis?.chroma,
            positionSec: positionSec,
            remainingSec: remaining,
            incoming: incoming,
            userDurationSec: preference.durationSec
        )

        guard plan.used else {
            transitionState = .fallback(reason: plan.reason ?? "分析不足，退回渐入渐出")
            RecentPlayHistory.shared.record(song)
            startCrossfadeMix(active: activeDeck, target: targetDeck, song: song,
                              duration: max(0.1, preference.durationSec), restoreTargetPitch: false,
                              generation: generation)
            return
        }

        transitionState = .active
        RecentPlayHistory.shared.record(song)
        // 速率匹配：新曲 deck 速率 = 当前速率 × 倍率（限幅 ±8%）。
        targetDeck.pitch.rate = _rate * plan.tempoFactor
        // 对齐当前曲下一个拍点再开始重叠：等待任务可被 seek / 重载取消，醒来后校验代次与目标 deck 未变。
        if plan.nextBeatOffset > 0 {
            let wait = Task { () -> Void in
                _ = try? await Task.sleep(nanoseconds: UInt64(plan.nextBeatOffset * 1_000_000_000))
            }
            automixWaitTask = wait
            await wait.value
            automixWaitTask = nil
        }
        guard generation == transitionGeneration else {
            teardownDeck(targetDeck)
            return
        }
        startCrossfadeMix(active: activeDeck, target: targetDeck, song: song,
                          duration: max(0.1, plan.overlapSec), restoreTargetPitch: true,
                          generation: generation)
    }

    /// 等功率重叠混合：旧曲余弦淡出、新曲正弦淡入；progress 与交接状态同步；增益整体乘用户主音量。
    private func startCrossfadeMix(active: Deck, target: Deck, song: Song,
                                   duration: Double, restoreTargetPitch: Bool, generation: Int) {
        let master = _volume
        active.node.volume = master * CrossfadeCurve.outGain(progress: 0)
        target.node.volume = master * CrossfadeCurve.inGain(progress: 0)
        crossfadeTimer?.invalidate()
        let start = Date()

        publishHandoff(song: song, deck: target, progress: 0)

        crossfadeTimer = Timer.scheduledTimer(withTimeInterval: 0.05, repeats: true) { [weak self] _ in
            guard let self else { return }
            guard generation == self.transitionGeneration else {
                self.crossfadeTimer?.invalidate()
                self.crossfadeTimer = nil
                return
            }
            let progress = min(1, Date().timeIntervalSince(start) / duration)
            let master = self._volume
            target.node.volume = master * CrossfadeCurve.inGain(progress: Double(progress))
            active.node.volume = master * CrossfadeCurve.outGain(progress: Double(progress))
            self.publishHandoff(song: song, deck: target, progress: progress)
            if progress >= 1 {
                self.crossfadeTimer?.invalidate()
                self.crossfadeTimer = nil
                self.teardownDeck(active)
                if restoreTargetPitch { target.pitch.rate = self._rate }
                // 主音量写回目标 deck：曲线只到 1，用户主音量 <1 时过渡后不能一直满音量。
                self.applyVolume(to: target)
                self.activeIsA = (self.deckA === target)
                self.transitionInFlight = false
                self.transitionState = .inactive
                self.handoffSubject.send(nil)
                self.publishSnapshot()
                // 过渡重叠期新曲就已播完（极短曲目）：切为主 deck 后立即推进，避免停在尾部静默。
                let endedWhileIncoming = target.pendingEnd
                target.pendingEnd = false
                if endedWhileIncoming {
                    self.handleItemEnded()
                }
            }
        }
    }

    /// 远程流头段采样收集（上限 12s），供 automix 分析。
    private func analyzeRemoteHead(decoder: RemoteStreamDecoder) -> SongTempoAnalysis? {
        let sampleRate = decoder.sampleRate
        let headFrameLimit = Int(12 * sampleRate)
        var headSamples: [Float] = []
        while headSamples.count < headFrameLimit, let buffer = try? decoder.nextBuffer() {
            guard let ch = buffer.floatChannelData?[0] else { continue }
            for i in 0..<Int(buffer.frameLength) { headSamples.append(ch[i]) }
        }
        return automixAnalyzer.analyze(samples: headSamples, sampleRate: sampleRate)
    }

    /// 首曲/直接装载（非过渡 incoming）本地播放时补头段分析：automix 模式下首次过渡需要当前曲 chroma。
    private func analyzeLocalHeadIfNeeded(_ deck: Deck) {
        let preference = loadTransitionPreference()
        guard preference.enabled, preference.mode == .automix, deck.headAnalysis == nil else { return }
        deck.headAnalysis = analyze(localFile: deck.file)
    }

    /// 本地文件头段采样读取（上限 12s），供 automix 分析。
    private func analyze(localFile: AVAudioFile?) -> SongTempoAnalysis? {
        guard let file = localFile else { return nil }
        let sampleRate = file.processingFormat.sampleRate
        let headFrames = AVAudioFrameCount(min(12 * sampleRate, Double(file.length)))
        guard let buffer = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: headFrames) else {
            return nil
        }
        do {
            file.framePosition = 0
            try file.read(into: buffer)
        } catch {
            return nil
        }
        guard let ch = buffer.floatChannelData?[0] else { return nil }
        let samples = (0..<Int(buffer.frameLength)).map { ch[$0] }
        return automixAnalyzer.analyze(samples: samples, sampleRate: sampleRate)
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
        return Double(deck.startFrameOffset + playerTime.sampleTime) / playerTime.sampleRate / Double(max(0.01, deck.pitch.rate))
    }

    // MARK: 网络恢复 / 中断 / 定时

    private func retryAfterNetworkRestore() {
        // 只对「因断网正在缓冲」的歌曲自动续播；用户主动暂停（isBuffering=false）不能自己又播起来。
        guard let song = currentSong, !isPlaying, isBuffering else { return }
        networkRetryTask?.cancel()
        let uid = song.uid
        let generation = loadGeneration
        networkRetryTask = Task { [weak self] in
            // 断网恢复后 2 秒内自动续播。
            try? await Task.sleep(nanoseconds: 2_000_000_000)
            guard !Task.isCancelled, let self,
                  self.currentSong?.uid == uid, self.loadGeneration == generation,
                  !self.isPlaying, self.isBuffering else { return }
            self.reload(song: song, at: self.positionSec, autoplay: true)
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
        timer.setEventHandler { [weak self] in
            FoliaLog.info("Playback", "sleep timer fired → pause")
            self?.pause()
        }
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
        positionSec = Double(deck.startFrameOffset + playerTime.sampleTime) / playerTime.sampleRate / Double(max(0.01, _rate))
        publishSnapshot()
    }

    // MARK: 工具

    private func ensureEngineRunning() throws {
        guard !engine.isRunning else { return }
        do {
            engine.prepare()
            try engine.start()
        } catch {
            FoliaLog.info("Playback", "engine start: \(error.localizedDescription)")
            throw SourceError(.notAvailable, "音频引擎启动失败：\(error.localizedDescription)")
        }
        guard engine.isRunning else {
            FoliaLog.info("Playback", "engine start: 启动后仍未运行")
            throw SourceError(.notAvailable, "音频引擎启动失败，请稍后重试。")
        }
    }

    private func teardownDeck(_ deck: Deck) {
        // 先递增代次再 stop()：stop() 会触发已挂的 .dataPlayedBack 完成回调，旧回调据此自弃。
        deck.pumpGeneration &+= 1
        deck.node.stop()
        deck.file = nil
        deck.decoder = nil
        deck.scheduledFrames = 0
        deck.currentSong = nil
        deck.isLocal = false
        deck.resourceLoaderDelegate = nil
        deck.headAnalysis = nil
        deck.pendingEnd = false
        deck.startFrameOffset = 0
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

// MARK: - 过渡设置对外契约（UI 经 PlaybackBridge 可选绑定取用）

/// 过渡生效状态。
public enum AutomixState: Equatable, Sendable {
    /// 未启用过渡。
    case inactive
    /// 自动过渡分析通过，拍点对齐 + 速率匹配生效中。
    case active
    /// 自动过渡条件不足，已退回交叉渐入渐出（携带原因）。
    case fallback(reason: String)
}

@MainActor
protocol PlaybackAutomixProviding: AnyObject {
    var transitionEnabled: Bool { get set }
    var transitionMode: TransitionMode { get set }
    var transitionDuration: Double { get set }
    var transitionState: AutomixState { get }
}
