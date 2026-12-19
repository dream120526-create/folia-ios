import Foundation
import AVFoundation
import AudioToolbox
import CoreMedia

// MARK: - 远程流解码器
// AVAssetReader 解码远程音频为 Float32 非交错 PCM，逐缓冲供给 AVAudioPlayerNode。
// 输出设置固定 44.1kHz / 立体声 / Float32，与标准 AVAudioFormat 对齐，避免格式搬移。

final class RemoteStreamDecoder {

    private let asset: AVURLAsset
    private var reader: AVAssetReader?
    private var output: AVAssetReaderTrackOutput?
    private(set) var duration: Double = 0
    private(set) var sampleRate: Double = 44_100
    private(set) var channelCount: AVAudioChannelCount = 2

    private let targetSampleRate: Double = 44_100
    private let targetChannels: AVAudioChannelCount = 2

    init(asset: AVURLAsset, durationHint: Double?) {
        self.asset = asset
        self.duration = durationHint ?? 0
    }

    /// 准备解码器：加载音频轨道、构建 reader 与 PCM 输出。
    func prepare() async throws {
        let tracks = try await asset.loadTracks(withMediaType: .audio)
        guard let track = tracks.first else {
            throw SourceError(.invalidResponse, "远程流无音频轨道")
        }

        let settings: [String: Any] = [
            AVFormatIDKey: kAudioFormatLinearPCM,
            AVLinearPCMBitDepthKey: 32,
            AVLinearPCMIsFloatKey: true,
            AVLinearPCMIsNonInterleaved: true,
            AVLinearPCMIsBigEndianKey: false,
            AVSampleRateKey: targetSampleRate,
            AVNumberOfChannelsKey: targetChannels,
        ]

        let reader = try AVAssetReader(asset: asset)
        let trackOutput = AVAssetReaderTrackOutput(track: track, outputSettings: settings)
        guard reader.canAdd(trackOutput) else {
            throw SourceError(.invalidResponse, "无法向 reader 添加音频输出")
        }
        reader.add(trackOutput)
        guard reader.startReading() else {
            let detail = reader.error?.localizedDescription ?? "status=\(reader.status.rawValue)"
            throw SourceError(.invalidResponse, "远程流开始读取失败: \(detail)")
        }

        self.reader = reader
        self.output = trackOutput

        // 补齐真实时长（hint 缺失时）。
        if duration <= 0 {
            let dur = asset.duration.seconds
            if dur.isFinite && dur > 0 { duration = dur }
        }
    }

    /// 取下一个 PCM 缓冲；流耗尽返回 nil。调用方在后台队列串行调用。
    func nextBuffer() throws -> AVAudioPCMBuffer? {
        guard let output else { return nil }
        var sampleBuffer: CMSampleBuffer?
        while true {
            sampleBuffer = output.copyNextSampleBuffer()
            if let sampleBuffer {
                if CMSampleBufferGetNumSamples(sampleBuffer) > 0 { break }
                continue   // 空样本：跳过，别当结尾
            }
            // 只有 reader.status == .failed 才是错误；.completed 才是正常 EOS。
            if let reader, reader.status == .failed {
                throw reader.error ?? SourceError(.invalidResponse, "远程流解码失败")
            }
            return nil
        }
        guard let sampleBuffer else { return nil }
        let frames = AVAudioFrameCount(CMSampleBufferGetNumSamples(sampleBuffer))

        guard let format = AVAudioFormat(
            standardFormatWithSampleRate: targetSampleRate,
            channels: targetChannels
        ) else {
            throw SourceError(.invalidResponse, "无法构造标准音频格式")
        }
        guard let pcm = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: frames) else {
            throw SourceError(.invalidResponse, "PCM 缓冲分配失败")
        }

        try sampleBuffer.withAudioBufferList { audioBufferList, _ in
            let bufferCount = Int(audioBufferList.count)
            for channel in 0..<Int(targetChannels) {
                guard channel < bufferCount,
                      let source = audioBufferList[channel].mData?
                        .assumingMemoryBound(to: Float.self),
                      let destination = pcm.floatChannelData?[channel] else { continue }
                for i in 0..<Int(frames) {
                    destination[i] = source[i]
                }
            }
        }
        pcm.frameLength = frames
        return pcm
    }

    /// 当前 reader 状态（调试/重试判断用）。
    var readerStatus: AVAssetReader.Status { reader?.status ?? .unknown }
}
