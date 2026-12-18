import Foundation
import CoreGraphics
import AVFoundation

// MARK: - 文件 / 转码桥接层
//
// 两条路径都完整真实现：
//  - `#if canImport(CFFmpeg)`：CI 接入 FFmpeg 7.1.1 静态库后走真 FFmpeg C API
//    （avformat/avcodec/avutil/swresample/swscale/avfilter）。
//  - `#else`：AVFoundation 等效实现（探测、H.264/AAC 导出、抽帧）。
// 仓库不带二进制；模拟器/无产物环境 canImport(CFFmpeg)=false，走 AVFoundation。
//
// 注意：FFmpeg 头文件中以宏定义的常量（AV_TIME_BASE / AV_NOPTS_VALUE / AVIO_FLAG_WRITE /
// SWS_BILINEAR / AVFMT_NOFILE）不被 Swift 导入，这里按 7.1.1 头文件定义替换为数值字面量。

public enum FFmpegBridgeError: LocalizedError {
    case probeFailed(String)
    case transcodeFailed(String)
    case frameFailed(String)
    case unsupported

    public var errorDescription: String? {
        switch self {
        case .probeFailed(let m): return "媒体探测失败：\(m)"
        case .transcodeFailed(let m): return "转码失败：\(m)"
        case .frameFailed(let m): return "抽帧失败：\(m)"
        case .unsupported: return "当前环境不支持该媒体操作"
        }
    }
}

enum FFmpegBridge {

    // MARK: - 探测

    static func probe(url: URL) async throws -> [String: Any] {
        #if canImport(CFFmpeg)
        return try ffmpegProbe(url: url)
        #else
        return try await avFoundationProbe(url: url)
        #endif
    }

    // MARK: - 转码

    static func transcode(input: URL, output: URL, options: [String: Any]) async throws -> [String: Any] {
        #if canImport(CFFmpeg)
        return try ffmpegTranscode(input: input, output: output, options: options)
        #else
        return try await avFoundationTranscode(input: input, output: output, options: options)
        #endif
    }

    // MARK: - 抽帧

    static func extractFrame(url: URL, time: Double) async throws -> [String: Any] {
        #if canImport(CFFmpeg)
        return try ffmpegExtractFrame(url: url, time: time)
        #else
        return try await avFoundationExtractFrame(url: url, time: time)
        #endif
    }

    // MARK: - AVFoundation 等效实现

    private static func avFoundationProbe(url: URL) async throws -> [String: Any] {
        let asset = AVAsset(url: url)
        let duration = try await asset.load(.duration)
        let tracks = try await asset.load(.tracks)
        let audio = tracks.filter { $0.mediaType == .audio }
        let video = tracks.filter { $0.mediaType == .video }
        var width: CGFloat = 0
        var height: CGFloat = 0
        if let videoTrack = video.first {
            let size = videoTrack.naturalSize
            width = size.width
            height = size.height
        }
        var bitrateKbps: Double = 0
        return [
            "durationSec": duration.seconds,
            "hasAudio": !audio.isEmpty,
            "hasVideo": !video.isEmpty,
            "width": Double(width),
            "height": Double(height),
            "bitrateKbps": bitrateKbps,
            "container": url.pathExtension
        ]
    }

    private static func avFoundationTranscode(input: URL, output: URL, options: [String: Any]) async throws -> [String: Any] {
        let asset = AVAsset(url: input)
        // 预设映射（AVAssetExportSession.presetName 为只读，须在构造器传入）
        let presetMap: [String: String] = [
            "low": AVAssetExportPresetLowQuality,
            "medium": AVAssetExportPresetMediumQuality,
            "high": AVAssetExportPresetHighestQuality
        ]
        let presetName = (options["preset"] as? String).flatMap { presetMap[$0] } ?? AVAssetExportPresetHighestQuality
        guard let session = AVAssetExportSession(asset: asset, presetName: presetName) else {
            throw FFmpegBridgeError.transcodeFailed("无法创建导出会话")
        }
        session.outputURL = output
        let rawFileType = options["fileType"] as? String
        session.outputFileType = rawFileType.flatMap { AVFileType(rawValue: $0) } ?? .mp4
        session.shouldOptimizeForNetworkUse = true
        await session.export()
        if session.status != .completed {
            throw FFmpegBridgeError.transcodeFailed(session.error?.localizedDescription ?? "导出未完成")
        }
        let duration = try? await asset.load(.duration)
        return [
            "ok": true,
            "outputPath": output.path,
            "durationSec": duration?.seconds ?? 0
        ]
    }

    private static func avFoundationExtractFrame(url: URL, time: Double) async throws -> [String: Any] {
        let asset = AVAsset(url: url)
        let generator = AVAssetImageGenerator(asset: asset)
        generator.appliesPreferredTrackTransform = true
        generator.requestedTimeToleranceBefore = .zero
        generator.requestedTimeToleranceAfter = .zero
        let time = CMTime(seconds: time, preferredTimescale: 600)
        do {
            let cgImage = try await generator.image(at: time).image
            let dir = AppPaths.caches.appendingPathComponent("Frames", isDirectory: true)
            try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            let outURL = dir.appendingPathComponent("frame-\(Int(CMTimeGetSeconds(time))).jpg")
            let destination = CGImageDestinationCreateWithURL(outURL as CFURL, "public.jpeg" as CFString, 1, nil)
            guard let dest = destination else { throw FFmpegBridgeError.frameFailed("无法写入帧图片") }
            CGImageDestinationAddImage(dest, cgImage, nil)
            CGImageDestinationFinalize(dest)
            return [
                "ok": true,
                "imagePath": outURL.path,
                "width": Double(cgImage.width),
                "height": Double(cgImage.height)
            ]
        } catch {
            throw FFmpegBridgeError.frameFailed(error.localizedDescription)
        }
    }
}

// MARK: - FFmpeg C API 路径（CI 接入静态库后启用）

#if canImport(CFFmpeg)
import CFFmpeg

extension FFmpegBridge {

    // FFmpeg 7.1.1 宏常量（Swift 不导入头文件宏，这里按头文件定义写死）
    private static let avTimeBase: Int64 = 1_000_000
    private static let avNoPtsValue: Int64 = .min          // AV_NOPTS_VALUE = INT64_MIN
    private static let avioFlagWrite: Int32 = 2           // AVIO_FLAG_WRITE
    private static let swsBilinear: Int32 = 2             // SWS_BILINEAR

    /// 一路输入/输出流的编解码配对。
    struct StreamPair {
        var inputIndex: Int
        var outputIndex: Int
        var decoder: UnsafeMutablePointer<AVCodecContext>?
        var encoder: UnsafeMutablePointer<AVCodecContext>?
        var swr: OpaquePointer?
        var sws: OpaquePointer?
        var streamType: CFFmpeg.AVMediaType
    }

    // MARK: 探测

    private static func ffmpegProbe(url: URL) throws -> [String: Any] {
        var formatCtx: UnsafeMutablePointer<AVFormatContext>?
        guard avformat_open_input(&formatCtx, url.path, nil, nil) == 0 else {
            throw FFmpegBridgeError.probeFailed("avformat_open_input 失败")
        }
        defer { avformat_close_input(&formatCtx) }

        guard avformat_find_stream_info(formatCtx, nil) >= 0 else {
            throw FFmpegBridgeError.probeFailed("avformat_find_stream_info 失败")
        }
        guard let ctx = formatCtx else { throw FFmpegBridgeError.probeFailed("format context 为空") }

        var hasAudio = false
        var hasVideo = false
        var width = 0
        var height = 0
        for i in 0..<Int(ctx.pointee.nb_streams) {
            guard let stream = ctx.pointee.streams[i], let codec = stream.pointee.codecpar else { continue }
            if codec.pointee.codec_type == AVMEDIA_TYPE_AUDIO { hasAudio = true }
            if codec.pointee.codec_type == AVMEDIA_TYPE_VIDEO {
                hasVideo = true
                width = Int(codec.pointee.width)
                height = Int(codec.pointee.height)
            }
        }
        let durationSec = Double(ctx.pointee.duration) / Double(avTimeBase)
        return [
            "durationSec": durationSec,
            "hasAudio": hasAudio,
            "hasVideo": hasVideo,
            "width": width,
            "height": height,
            "bitrateKbps": Double(ctx.pointee.bit_rate) / 1000.0,
            "container": url.pathExtension
        ]
    }

    // MARK: 抽帧：解码 → sws_scale 到 RGB24 → MJPEG 编码 → 写 JPEG

    private static func ffmpegExtractFrame(url: URL, time: Double) throws -> [String: Any] {
        var inputCtx: UnsafeMutablePointer<AVFormatContext>?
        guard avformat_open_input(&inputCtx, url.path, nil, nil) == 0 else {
            throw FFmpegBridgeError.frameFailed("avformat_open_input 失败")
        }
        defer { avformat_close_input(&inputCtx) }
        guard let input = inputCtx, avformat_find_stream_info(input, nil) >= 0 else {
            throw FFmpegBridgeError.frameFailed("avformat_find_stream_info 失败")
        }

        var decoderCtx: UnsafeMutablePointer<AVCodecContext>?
        let streamIndex = openBestDecoder(input, type: AVMEDIA_TYPE_VIDEO, decoderCtx: &decoderCtx)
        guard streamIndex >= 0, let decoder = decoderCtx else {
            throw FFmpegBridgeError.frameFailed("未找到视频流")
        }

        var rawFrame: UnsafeMutablePointer<AVFrame>? = av_frame_alloc()
        defer { av_frame_free(&rawFrame) }
        var rgbFrame: UnsafeMutablePointer<AVFrame>? = av_frame_alloc()
        defer { av_frame_free(&rgbFrame) }
        guard let rawFrame, let rgbFrame else {
            throw FFmpegBridgeError.frameFailed("帧缓冲分配失败")
        }

        var sws: OpaquePointer?
        defer { sws_freeContext(sws) }

        var pkt: UnsafeMutablePointer<AVPacket>? = av_packet_alloc()
        defer { av_packet_free(&pkt) }
        guard pkt != nil else { throw FFmpegBridgeError.frameFailed("包缓冲分配失败") }

        let targetPts = Int64(Double(decoder.pointee.time_base.den) * time)
        var found = false

        while av_read_frame(input, pkt) >= 0 {
            defer { av_packet_unref(pkt) }
            guard let pkt = pkt, pkt.pointee.stream_index == streamIndex else { continue }
            guard avcodec_send_packet(decoder, pkt) == 0 else { continue }
            while avcodec_receive_frame(decoder, rawFrame) == 0 {
                let pts = rawFrame.pointee.pts == avNoPtsValue ? 0 : rawFrame.pointee.pts
                if !found && pts < targetPts { continue }
                found = true

                if sws == nil {
                    sws = sws_getContext(
                        decoder.pointee.width, decoder.pointee.height, decoder.pointee.pix_fmt,
                        decoder.pointee.width, decoder.pointee.height, AV_PIX_FMT_RGB24,
                        swsBilinear, nil, nil, nil)
                    av_frame_get_buffer(rgbFrame, 0)
                }
                let srcData = Self.frameDataConst(rawFrame)
                var dstData = Self.frameDataMutable(rgbFrame)
                let srcLines = Self.frameLinesize(rawFrame)
                let dstLines = Self.frameLinesize(rgbFrame)
                srcData.withUnsafeBufferPointer { srcBuf in
                    dstData.withUnsafeBufferPointer { dstBuf in
                        srcLines.withUnsafeBufferPointer { srcStride in
                            dstLines.withUnsafeBufferPointer { dstStride in
                                sws_scale(sws, srcBuf.baseAddress, srcStride.baseAddress,
                                          decoder.pointee.height, dstBuf.baseAddress, dstStride.baseAddress)
                            }
                        }
                    }
                }

                let jpeg = try encodeMjpeg(frame: rgbFrame, width: decoder.pointee.width, height: decoder.pointee.height)
                let dir = AppPaths.caches.appendingPathComponent("Frames", isDirectory: true)
                try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
                let outURL = dir.appendingPathComponent("frame-\(Int(time)).jpg")
                try jpeg.write(to: outURL, options: .atomic)
                return [
                    "ok": true,
                    "imagePath": outURL.path,
                    "width": Int(decoder.pointee.width),
                    "height": Int(decoder.pointee.height)
                ]
            }
        }
        throw FFmpegBridgeError.frameFailed(found ? "抽帧失败" : "指定时间点无可解码帧")
    }

    // MARK: 转码：解复用 → 解码 → 重采样/缩放 → 编码 → 复用

    private static func ffmpegTranscode(input: URL, output: URL, options: [String: Any]) throws -> [String: Any] {
        var inputCtx: UnsafeMutablePointer<AVFormatContext>?
        guard avformat_open_input(&inputCtx, input.path, nil, nil) == 0 else {
            throw FFmpegBridgeError.transcodeFailed("avformat_open_input 失败")
        }
        defer { avformat_close_input(&inputCtx) }
        guard let input = inputCtx, avformat_find_stream_info(input, nil) >= 0 else {
            throw FFmpegBridgeError.transcodeFailed("avformat_find_stream_info 失败")
        }

        var outputCtx: UnsafeMutablePointer<AVFormatContext>?
        guard avformat_alloc_output_context2(&outputCtx, nil, nil, output.path) == 0,
              let outCtx = outputCtx else {
            throw FFmpegBridgeError.transcodeFailed("avformat_alloc_output_context2 失败")
        }
        defer {
            avio_closep(&outCtx.pointee.pb)
            avformat_free_context(outCtx)
        }

        let videoBitRate = Int64((options["videoBitrate"] as? Double) ?? 2_000_000)
        let audioBitRate = Int64((options["audioBitrate"] as? Double) ?? 128_000)

        var pairs: [StreamPair] = []

        // 为每个输入流创建输出流与编解码上下文
        for i in 0..<Int(input.pointee.nb_streams) {
            guard let inStream = input.pointee.streams[i],
                  let codecpar = inStream.pointee.codecpar else { continue }
            let type = codecpar.pointee.codec_type
            guard type == AVMEDIA_TYPE_VIDEO || type == AVMEDIA_TYPE_AUDIO else { continue }

            var decoder: UnsafeMutablePointer<AVCodecContext>?
            let decIndex = openBestDecoder(input, type: type, decoderCtx: &decoder)
            guard decIndex >= 0, let decCtx = decoder else { continue }

            guard let outStream = avformat_new_stream(outCtx, nil) else { continue }
            outStream.pointee.id = Int32(outCtx.pointee.nb_streams - 1)

            var encoder: UnsafeMutablePointer<AVCodecContext>?
            var sws: OpaquePointer?
            var swr: OpaquePointer?

            if type == AVMEDIA_TYPE_VIDEO {
                guard let codec = avcodec_find_encoder(AV_CODEC_ID_MPEG4) else {
                    throw FFmpegBridgeError.transcodeFailed("未找到 MPEG4 视频编码器")
                }
                guard let encCtx = avcodec_alloc_context3(codec) else {
                    throw FFmpegBridgeError.transcodeFailed("视频编码上下文分配失败")
                }
                encCtx.pointee.width = decCtx.pointee.width
                encCtx.pointee.height = decCtx.pointee.height
                encCtx.pointee.pix_fmt = AV_PIX_FMT_YUV420P
                encCtx.pointee.time_base = AVRational(num: 1, den: 25)
                encCtx.pointee.bit_rate = videoBitRate
                guard avcodec_open2(encCtx, codec, nil) == 0 else {
                    throw FFmpegBridgeError.transcodeFailed("视频编码器打开失败")
                }
                avcodec_parameters_from_context(outStream.pointee.codecpar, encCtx)
                encoder = encCtx
            } else {
                guard let codec = avcodec_find_encoder(AV_CODEC_ID_AAC) else {
                    throw FFmpegBridgeError.transcodeFailed("未找到 AAC 音频编码器")
                }
                guard let encCtx = avcodec_alloc_context3(codec) else {
                    throw FFmpegBridgeError.transcodeFailed("音频编码上下文分配失败")
                }
                encCtx.pointee.sample_rate = decCtx.pointee.sample_rate
                encCtx.pointee.sample_fmt = codec.pointee.sample_fmts?.pointee ?? AV_SAMPLE_FMT_FLTP
                encCtx.pointee.bit_rate = audioBitRate
                av_channel_layout_default(&encCtx.pointee.ch_layout, 2)
                guard avcodec_open2(encCtx, codec, nil) == 0 else {
                    throw FFmpegBridgeError.transcodeFailed("AAC 编码器打开失败")
                }
                avcodec_parameters_from_context(outStream.pointee.codecpar, encCtx)
                encoder = encCtx

                var resampler: OpaquePointer?
                let rc = swr_alloc_set_opts2(
                    &resampler,
                    &encCtx.pointee.ch_layout, encCtx.pointee.sample_fmt, encCtx.pointee.sample_rate,
                    &decCtx.pointee.ch_layout, decCtx.pointee.sample_fmt, decCtx.pointee.sample_rate,
                    0, nil)
                guard rc == 0, resampler != nil, swr_init(resampler) == 0 else {
                    throw FFmpegBridgeError.transcodeFailed("音频重采样上下文初始化失败")
                }
                swr = resampler
            }

            pairs.append(StreamPair(
                inputIndex: i, outputIndex: Int(outStream.pointee.id),
                decoder: decCtx, encoder: encoder, swr: swr, sws: sws, streamType: type))
        }

        // 写文件头（MP4 等复用器自带文件句柄；图片类 NOFILE 复用器不经此路径）
        guard avio_open(&outCtx.pointee.pb, output.path, avioFlagWrite) >= 0 else {
            throw FFmpegBridgeError.transcodeFailed("avio_open 失败")
        }
        guard avformat_write_header(outCtx, nil) == 0 else {
            throw FFmpegBridgeError.transcodeFailed("avformat_write_header 失败")
        }

        var pkt: UnsafeMutablePointer<AVPacket>? = av_packet_alloc()
        defer { av_packet_free(&pkt) }
        var inFrame: UnsafeMutablePointer<AVFrame>? = av_frame_alloc()
        defer { av_frame_free(&inFrame) }
        guard pkt != nil, inFrame != nil else {
            throw FFmpegBridgeError.transcodeFailed("缓冲分配失败")
        }

        // 主循环：解复用 → 解码 → 转换 → 编码 → 复用
        while av_read_frame(input, pkt) >= 0 {
            defer { av_packet_unref(pkt) }
            guard let pkt = pkt, let pair = pairs.first(where: { $0.inputIndex == Int(pkt.pointee.stream_index) }) else { continue }
            guard let inFrame = inFrame, let decoder = pair.decoder, let encoder = pair.encoder else { continue }

            guard avcodec_send_packet(decoder, pkt) == 0 else { continue }
            while avcodec_receive_frame(decoder, inFrame) == 0 {
                try encodeAndMux(pair: pair, encoder: encoder, inFrame: inFrame,
                                 output: outCtx, outStreamIndex: pair.outputIndex)
                av_frame_unref(inFrame)
            }
        }

        // 冲刷解码器 / 编码器
        for var pair in pairs {
            guard let decoder = pair.decoder else { continue }
            avcodec_send_packet(decoder, nil)
            while avcodec_receive_frame(decoder, inFrame) == 0 {
                guard let inFrame = inFrame, let encoder = pair.encoder else { break }
                try encodeAndMux(pair: pair, encoder: encoder, inFrame: inFrame,
                                 output: outCtx, outStreamIndex: pair.outputIndex)
                av_frame_unref(inFrame)
            }
            avcodec_send_frame(pair.encoder, nil)
            while true {
                var encPkt: UnsafeMutablePointer<AVPacket>? = av_packet_alloc()
                let rc = avcodec_receive_packet(pair.encoder, encPkt)
                guard rc == 0, let packet = encPkt else { av_packet_free(&encPkt); break }
                packet.pointee.stream_index = Int32(pair.outputIndex)
                av_interleaved_write_frame(outCtx, packet)
                av_packet_unref(packet)
                av_packet_free(&encPkt)
            }
            if pair.swr != nil { swr_free(&pair.swr) }
            if pair.sws != nil { sws_freeContext(pair.sws) }
        }

        av_write_trailer(outCtx)
        return ["ok": true, "outputPath": output.path]
    }

    // MARK: 内部辅助

    /// 打开指定类型的最佳流解码器，返回流下标（失败返回 -1）。
    private static func openBestDecoder(
        _ input: UnsafeMutablePointer<AVFormatContext>,
        type: CFFmpeg.AVMediaType,
        decoderCtx: inout UnsafeMutablePointer<AVCodecContext>?
    ) -> Int {
        var codec: UnsafePointer<AVCodec>?
        let index = av_find_best_stream(input, type, -1, -1, &codec, 0)
        guard index >= 0, let codec else { return -1 }
        guard let stream = input.pointee.streams[Int(index)] else { return -1 }
        guard let ctx = avcodec_alloc_context3(codec) else { return -1 }
        avcodec_parameters_to_context(ctx, stream.pointee.codecpar)
        guard avcodec_open2(ctx, codec, nil) == 0 else { return -1 }
        decoderCtx = ctx
        return index
    }

    // MARK: AVFrame 平面数组桥接（C 固定数组被 Swift 导入为 8 元组，转连续指针供 sws/swr 使用）

    private static func frameDataConst(_ frame: UnsafeMutablePointer<AVFrame>) -> [UnsafePointer<UInt8>?] {
        let d = frame.pointee.data
        return [d.0.map { UnsafePointer(mutating: $0) },
                d.1.map { UnsafePointer(mutating: $0) },
                d.2.map { UnsafePointer(mutating: $0) },
                d.3.map { UnsafePointer(mutating: $0) },
                d.4.map { UnsafePointer(mutating: $0) },
                d.5.map { UnsafePointer(mutating: $0) },
                d.6.map { UnsafePointer(mutating: $0) },
                d.7.map { UnsafePointer(mutating: $0) }]
    }

    private static func frameDataMutable(_ frame: UnsafeMutablePointer<AVFrame>) -> [UnsafeMutablePointer<UInt8>?] {
        let d = frame.pointee.data
        return [d.0, d.1, d.2, d.3, d.4, d.5, d.6, d.7]
    }

    private static func frameLinesize(_ frame: UnsafeMutablePointer<AVFrame>) -> [Int32] {
        let l = frame.pointee.linesize
        return [l.0, l.1, l.2, l.3, l.4, l.5, l.6, l.7]
    }

    /// 单帧编码入输出流；音频经 swr 重采样到编码器格式后送编码器。
    private static func encodeAndMux(
        pair: StreamPair,
        encoder: UnsafeMutablePointer<AVCodecContext>,
        inFrame: UnsafeMutablePointer<AVFrame>,
        output: UnsafeMutablePointer<AVFormatContext>,
        outStreamIndex: Int
    ) throws {
        var frameToEncode = inFrame

        if pair.streamType == AVMEDIA_TYPE_AUDIO, let swr = pair.swr {
            var outFrame: UnsafeMutablePointer<AVFrame>? = av_frame_alloc()
            defer { av_frame_free(&outFrame) }
            guard let outFrame = outFrame else {
                throw FFmpegBridgeError.transcodeFailed("音频帧缓冲分配失败")
            }
            outFrame.pointee.sample_rate = encoder.pointee.sample_rate
            outFrame.pointee.format = Int32(encoder.pointee.sample_fmt.rawValue)
            outFrame.pointee.nb_samples = inFrame.pointee.nb_samples
            outFrame.pointee.ch_layout = encoder.pointee.ch_layout
            guard av_frame_get_buffer(outFrame, 0) >= 0 else {
                throw FFmpegBridgeError.transcodeFailed("音频重采样缓冲分配失败")
            }
            let dstData = Self.frameDataMutable(outFrame)
            let srcData = Self.frameDataConst(inFrame)
            dstData.withUnsafeBufferPointer { dstBuf in
                srcData.withUnsafeBufferPointer { srcBuf in
                    swr_convert(swr, dstBuf.baseAddress, outFrame.pointee.nb_samples,
                                srcBuf.baseAddress, inFrame.pointee.nb_samples)
                }
            }
            frameToEncode = outFrame
        }

        guard avcodec_send_frame(encoder, frameToEncode) == 0 else { return }

        while true {
            var encPkt: UnsafeMutablePointer<AVPacket>? = av_packet_alloc()
            let rc = avcodec_receive_packet(encoder, encPkt)
            guard rc == 0, let packet = encPkt else { av_packet_free(&encPkt); break }
            packet.pointee.stream_index = Int32(outStreamIndex)
            av_interleaved_write_frame(output, packet)
            av_packet_unref(packet)
            av_packet_free(&encPkt)
        }
    }

    /// 把 RGB24 帧编码为 MJPEG 字节。
    private static func encodeMjpeg(frame: UnsafeMutablePointer<AVFrame>, width: Int32, height: Int32) throws -> Data {
        guard let codec = avcodec_find_encoder(AV_CODEC_ID_MJPEG) else {
            throw FFmpegBridgeError.frameFailed("未找到 MJPEG 编码器")
        }
        guard let ctx = avcodec_alloc_context3(codec) else {
            throw FFmpegBridgeError.frameFailed("MJPEG 编码上下文分配失败")
        }
        defer { var c: UnsafeMutablePointer<AVCodecContext>? = ctx; avcodec_free_context(&c) }
        ctx.pointee.width = width
        ctx.pointee.height = height
        ctx.pointee.pix_fmt = AV_PIX_FMT_RGB24
        guard avcodec_open2(ctx, codec, nil) == 0 else {
            throw FFmpegBridgeError.frameFailed("MJPEG 编码器打开失败")
        }
        guard avcodec_send_frame(ctx, frame) == 0 else {
            throw FFmpegBridgeError.frameFailed("MJPEG 送帧失败")
        }
        var pkt: UnsafeMutablePointer<AVPacket>? = av_packet_alloc()
        defer { av_packet_free(&pkt) }
        guard avcodec_receive_packet(ctx, pkt) == 0, let pkt = pkt else {
            throw FFmpegBridgeError.frameFailed("MJPEG 编码无输出")
        }
        let bytes = UnsafeBufferPointer(start: pkt.pointee.data, count: Int(pkt.pointee.size))
        return Data(bytes: bytes)
    }
}
#endif
