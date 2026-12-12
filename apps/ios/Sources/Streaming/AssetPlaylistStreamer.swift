import AVFoundation
import CoreMedia
import Foundation
import HaishinKit

enum UnattendedSourceState: Equatable {
    case idle
    case preparing
    case playing
    case finished
    case error
}

final class AssetPlaylistStreamer: @unchecked Sendable {
    var onStateChange: ((UnattendedSourceState, String) -> Void)?
    var onPlaybackChange: ((String, Int, Int) -> Void)?
    var onTTSStatus: ((String) -> Void)?

    private struct ReaderBundle {
        let reader: AVAssetReader
        let output: AVAssetReaderTrackOutput
        let trackStart: CMTime
    }

    private let controlQueue = DispatchQueue(label: "com.qicheng.zhibo.playlist.control")
    private let videoQueue = DispatchQueue(label: "com.qicheng.zhibo.playlist.video", qos: .userInitiated)
    private let audioQueue = DispatchQueue(label: "com.qicheng.zhibo.playlist.audio", qos: .userInitiated)
    private let ttsQueue = DispatchQueue(label: "com.qicheng.zhibo.playlist.tts", qos: .userInitiated)
    private let hostClock = CMClockGetHostTimeClock()
    private let stateLock = NSLock()

    private var generation: UInt64 = 0
    private var running = false
    private var currentMediaSeconds: Double = 0
    private var ttsActive = false
    private var audioMode: UnattendedAudioMode = .original

    private var items: [PlaylistItem] = []
    private var playbackMode: PlaybackMode = .sequential
    private var loops = false
    private var sequencer = PlaylistSequencer()
    private var stream: RTMPStream?
    private var activeReaders: [AVAssetReader] = []
    private var timelineOffset = CMTime.zero
    private var nextTTSEndSeconds = 0.0

    func start(
        items: [PlaylistItem],
        mode: PlaybackMode,
        loop: Bool,
        audioMode: UnattendedAudioMode,
        stream: RTMPStream
    ) async throws {
        stop(notify: false)
        let preparationGeneration = currentGeneration()
        guard let first = items.first else {
            throw AssetStreamerError.missingVideoTrack
        }
        let asset = AVAsset(url: first.localURL)
        let tracks = try await asset.load(.tracks)
        guard currentGeneration() == preparationGeneration else { throw CancellationError() }
        guard tracks.contains(where: { $0.mediaType == .video }) else {
            throw AssetStreamerError.missingVideoTrack
        }
        let newGeneration = invalidateGeneration()
        controlQueue.sync {
            self.items = items
            self.playbackMode = mode
            self.loops = loop
            self.stream = stream
            self.sequencer.reset()
            self.timelineOffset = .zero
            self.activeReaders = []
        }
        stateLock.withCriticalSection {
            self.audioMode = audioMode
            self.running = true
            self.currentMediaSeconds = 0
            self.ttsActive = false
            self.nextTTSEndSeconds = 0
        }
        emitState(.preparing, "正在准备素材解码；推流音频与视频均来自本地文件。")
        controlQueue.async { [weak self] in
            self?.playNext(generation: newGeneration)
        }
    }

    func stop() {
        stop(notify: true)
    }

    func enqueueTTS(_ audio: TTSAudio) throws {
        stateLock.lock()
        let isRunning = running
        stateLock.unlock()
        guard isRunning else {
            throw AssetStreamerError.notStreaming
        }
        let currentGeneration = currentGeneration()
        ttsQueue.async { [weak self] in
            self?.playTTS(audio, generation: currentGeneration)
        }
    }

    deinit {
        _ = invalidateGeneration()
    }

    private func stop(notify: Bool) {
        _ = invalidateGeneration()
        stateLock.withCriticalSection {
            running = false
            ttsActive = false
        }
        controlQueue.sync {
            activeReaders.forEach { $0.cancelReading() }
            activeReaders.removeAll()
            stream = nil
            items = []
            sequencer.reset()
        }
        if notify {
            emitState(.idle, "素材解码已停止。")
        }
    }

    private func playNext(generation expectedGeneration: UInt64) {
        guard isValid(expectedGeneration), let stream else { return }
        guard let index = sequencer.nextIndex(itemCount: items.count, mode: playbackMode, loop: loops) else {
            stateLock.withCriticalSection { running = false }
            emitState(.finished, "播放列表已结束。")
            return
        }
        let item = items[index]
        let asset = AVAsset(url: item.localURL)
        do {
            guard let video = try Self.makeReader(asset: asset, mediaType: .video) else {
                throw AssetStreamerError.missingVideoTrack
            }
            let audio = try Self.makeReader(asset: asset, mediaType: .audio)
            activeReaders = [video.reader] + (audio.map { [$0.reader] } ?? [])
            let itemOffset = timelineOffset
            let duration = asset.duration.isNumeric ? asset.duration : CMTime.invalid
            let itemStart = video.trackStart
            let hostStart = CMTimeAdd(CMClockGetTime(hostClock), CMTime(seconds: 0.08, preferredTimescale: 600))
            onMain { [weak self] in
                self?.onPlaybackChange?(item.displayName, index + 1, self?.items.count ?? 0)
            }
            emitState(
                .playing,
                audio == nil
                    ? "正在解码：\(item.displayName)。此素材无原声音轨。"
                    : "正在解码：\(item.displayName)，音视频样本按时间戳送入推流器。"
            )
            videoQueue.async { [weak self] in
                self?.readVideo(
                    bundle: video,
                    stream: stream,
                    itemStart: itemStart,
                    itemOffset: itemOffset,
                    itemDuration: duration,
                    hostStart: hostStart,
                    generation: expectedGeneration
                )
            }
            if let audio {
                audioQueue.async { [weak self] in
                    self?.readOriginalAudio(
                        bundle: audio,
                        stream: stream,
                        itemStart: audio.trackStart,
                        itemOffset: itemOffset,
                        hostStart: hostStart,
                        generation: expectedGeneration
                    )
                }
            }
        } catch {
            fail(error.localizedDescription, generation: expectedGeneration)
        }
    }

    private func readVideo(
        bundle: ReaderBundle,
        stream: RTMPStream,
        itemStart: CMTime,
        itemOffset: CMTime,
        itemDuration: CMTime,
        hostStart: CMTime,
        generation expectedGeneration: UInt64
    ) {
        var finalOffset = itemOffset
        while isValid(expectedGeneration), let sample = bundle.output.copyNextSampleBuffer() {
            guard CMSampleBufferDataIsReady(sample) else { continue }
            let elapsed = CMTimeSubtract(sample.presentationTimeStamp, itemStart)
            let presentation = CMTimeAdd(itemOffset, elapsed)
            guard wait(until: CMTimeAdd(hostStart, elapsed), generation: expectedGeneration) else { return }
            guard let output = SampleBufferTiming.retime(sample, presentationTimeStamp: presentation) else { continue }
            stream.appendSampleBuffer(output)
            stateLock.withCriticalSection { currentMediaSeconds = presentation.seconds }
            let duration = sample.duration.isNumeric ? sample.duration : CMTime(seconds: 1.0 / 30.0, preferredTimescale: 600)
            finalOffset = CMTimeAdd(presentation, duration)
        }
        guard isValid(expectedGeneration) else { return }
        if bundle.reader.status == .failed {
            fail(bundle.reader.error?.localizedDescription ?? "素材视频解码失败", generation: expectedGeneration)
            return
        }
        if itemDuration.isNumeric {
            finalOffset = CMTimeAdd(itemOffset, itemDuration)
        }
        controlQueue.async { [weak self] in
            guard let self, self.isValid(expectedGeneration) else { return }
            self.activeReaders.forEach { $0.cancelReading() }
            self.activeReaders.removeAll()
            self.timelineOffset = finalOffset
            self.playNext(generation: expectedGeneration)
        }
    }

    private func readOriginalAudio(
        bundle: ReaderBundle,
        stream: RTMPStream,
        itemStart: CMTime,
        itemOffset: CMTime,
        hostStart: CMTime,
        generation expectedGeneration: UInt64
    ) {
        while isValid(expectedGeneration), let sample = bundle.output.copyNextSampleBuffer() {
            guard CMSampleBufferDataIsReady(sample) else { continue }
            let elapsed = CMTimeSubtract(sample.presentationTimeStamp, itemStart)
            let presentation = CMTimeAdd(itemOffset, elapsed)
            guard wait(until: CMTimeAdd(hostStart, elapsed), generation: expectedGeneration) else { return }
            if shouldReplaceOriginalAudio() { continue }
            guard let output = SampleBufferTiming.retime(sample, presentationTimeStamp: presentation) else { continue }
            stream.appendSampleBuffer(output)
        }
        if bundle.reader.status == .failed, isValid(expectedGeneration) {
            fail(bundle.reader.error?.localizedDescription ?? "素材原声解码失败", generation: expectedGeneration)
        }
    }

    private func playTTS(_ audio: TTSAudio, generation expectedGeneration: UInt64) {
        guard isValid(expectedGeneration) else { return }
        guard currentAudioMode() == .ttsPriority else {
            onMain { [weak self] in
                self?.onTTSStatus?("当前为视频原声模式：已收到 TTS，但未混入、未推流。")
            }
            return
        }
        do {
            guard let stream = controlQueue.sync(execute: { self.stream }) else {
                throw AssetStreamerError.notStreaming
            }
            let decoded = try TTSPCMDecoder.decode(audio)
            defer { try? FileManager.default.removeItem(at: decoded.cleanupURL) }
            let schedule = stateLock.withCriticalSection { (currentMediaSeconds, nextTTSEndSeconds) }
            let startSeconds = max(schedule.0 + 0.06, schedule.1)
            let startTime = CMTime(seconds: startSeconds, preferredTimescale: 44_100)
            let hostStart = CMTimeAdd(CMClockGetTime(hostClock), CMTime(seconds: 0.06, preferredTimescale: 600))
            stateLock.withCriticalSection { ttsActive = true }
            defer { stateLock.withCriticalSection { ttsActive = false } }
            onMain { [weak self] in
                self?.onTTSStatus?("TTS 已解码为 PCM，正在替换原声并送入 RTMP 推流链路。")
            }
            var finalSeconds = startSeconds
            while isValid(expectedGeneration), let sample = decoded.output.copyNextSampleBuffer() {
                guard currentAudioMode() == .ttsPriority else {
                    onMain { [weak self] in self?.onTTSStatus?("音频模式已切换，TTS 推流已中止。") }
                    return
                }
                let elapsed = CMTimeSubtract(sample.presentationTimeStamp, decoded.trackStart)
                let presentation = CMTimeAdd(startTime, elapsed)
                guard wait(until: CMTimeAdd(hostStart, elapsed), generation: expectedGeneration) else { return }
                guard let output = SampleBufferTiming.retime(sample, presentationTimeStamp: presentation) else { continue }
                stream.appendSampleBuffer(output)
                let duration = sample.duration.isNumeric ? sample.duration.seconds : 0
                finalSeconds = max(finalSeconds, presentation.seconds + duration)
                stateLock.withCriticalSection { nextTTSEndSeconds = finalSeconds }
            }
            if decoded.reader.status == .failed {
                throw decoded.reader.error ?? AssetStreamerError.readerFailed
            }
            onMain { [weak self] in
                self?.onTTSStatus?("TTS PCM 片段已送完，TTS 替换期结束。")
            }
        } catch {
            onMain { [weak self] in
                self?.onTTSStatus?("TTS 推流失败：\(error.localizedDescription)")
            }
        }
    }

    private static func makeReader(asset: AVAsset, mediaType: AVMediaType) throws -> ReaderBundle? {
        guard let track = asset.tracks(withMediaType: mediaType).first else { return nil }
        let settings: [String: Any]
        if mediaType == .video {
            settings = [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange]
        } else {
            settings = PCMOutputSettings.assetsReaderSettings
        }
        let output = AVAssetReaderTrackOutput(track: track, outputSettings: settings)
        output.alwaysCopiesSampleData = true
        let reader = try AVAssetReader(asset: asset)
        guard reader.canAdd(output) else {
            throw mediaType == .video ? AssetStreamerError.cannotAddVideoOutput : AssetStreamerError.cannotAddAudioOutput
        }
        reader.add(output)
        guard reader.startReading() else {
            throw reader.error ?? AssetStreamerError.readerFailed
        }
        return ReaderBundle(reader: reader, output: output, trackStart: track.timeRange.start)
    }

    private func wait(until target: CMTime, generation expectedGeneration: UInt64) -> Bool {
        while isValid(expectedGeneration) {
            let remaining = CMTimeSubtract(target, CMClockGetTime(hostClock)).seconds
            guard remaining > 0 else { return true }
            Thread.sleep(forTimeInterval: min(remaining, 0.04))
        }
        return false
    }

    private func fail(_ message: String, generation expectedGeneration: UInt64) {
        controlQueue.async { [weak self] in
            guard let self, self.isValid(expectedGeneration) else { return }
            _ = self.invalidateGeneration()
            self.stateLock.withCriticalSection { self.running = false; self.ttsActive = false }
            self.activeReaders.forEach { $0.cancelReading() }
            self.activeReaders.removeAll()
            self.emitState(.error, message)
        }
    }

    private func shouldReplaceOriginalAudio() -> Bool {
        stateLock.withCriticalSection { audioMode == .ttsPriority && ttsActive }
    }

    private func currentAudioMode() -> UnattendedAudioMode {
        stateLock.withCriticalSection { audioMode }
    }

    private func currentGeneration() -> UInt64 {
        stateLock.withCriticalSection { generation }
    }

    @discardableResult
    private func invalidateGeneration() -> UInt64 {
        stateLock.withCriticalSection {
            generation &+= 1
            return generation
        }
    }

    private func isValid(_ expectedGeneration: UInt64) -> Bool {
        stateLock.withCriticalSection { generation == expectedGeneration && running }
    }

    private func emitState(_ state: UnattendedSourceState, _ message: String) {
        onMain { [weak self] in
            self?.onStateChange?(state, message)
        }
    }

    private func onMain(_ block: @escaping () -> Void) {
        DispatchQueue.main.async(execute: block)
    }
}

private extension NSLock {
    func withCriticalSection<T>(_ body: () throws -> T) rethrows -> T {
        lock()
        defer { unlock() }
        return try body()
    }
}
