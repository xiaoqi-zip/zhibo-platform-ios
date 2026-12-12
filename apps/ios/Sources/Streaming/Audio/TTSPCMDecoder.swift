import AVFoundation
import Foundation

struct TTSPCMDecoder {
    struct DecodedAudio {
        let reader: AVAssetReader
        let output: AVAssetReaderTrackOutput
        let trackStart: CMTime
        let cleanupURL: URL
    }

    static func decode(_ audio: TTSAudio) throws -> DecodedAudio {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(audio.suggestedFilename)
        do {
            try audio.data.write(to: url, options: .atomic)
            let asset = AVAsset(url: url)
            let tracks = asset.tracks(withMediaType: .audio)
            guard let track = tracks.first else {
                throw AssetStreamerError.missingAudioTrack
            }
            let output = AVAssetReaderTrackOutput(track: track, outputSettings: PCMOutputSettings.assetsReaderSettings)
            let reader = try AVAssetReader(asset: asset)
            guard reader.canAdd(output) else {
                throw AssetStreamerError.cannotAddAudioOutput
            }
            reader.add(output)
            guard reader.startReading() else {
                throw reader.error ?? AssetStreamerError.readerFailed
            }
            return DecodedAudio(reader: reader, output: output, trackStart: track.timeRange.start, cleanupURL: url)
        } catch {
            try? FileManager.default.removeItem(at: url)
            throw error
        }
    }
}

enum PCMOutputSettings {
    static let assetsReaderSettings: [String: Any] = [
        AVFormatIDKey: kAudioFormatLinearPCM,
        AVSampleRateKey: 44_100,
        AVNumberOfChannelsKey: 2,
        AVLinearPCMBitDepthKey: 16,
        AVLinearPCMIsFloatKey: false,
        AVLinearPCMIsBigEndianKey: false,
        AVLinearPCMIsNonInterleaved: false
    ]
}

enum AssetStreamerError: LocalizedError {
    case missingVideoTrack
    case missingAudioTrack
    case cannotAddVideoOutput
    case cannotAddAudioOutput
    case readerFailed
    case notStreaming

    var errorDescription: String? {
        switch self {
        case .missingVideoTrack: return "素材没有可用视频轨。"
        case .missingAudioTrack: return "TTS 文件没有可解码音轨。"
        case .cannotAddVideoOutput: return "无法建立素材视频解码输出。"
        case .cannotAddAudioOutput: return "无法建立 PCM 音频解码输出。"
        case .readerFailed: return "AVAssetReader 无法开始解码。"
        case .notStreaming: return "无人直播尚未启动，TTS 音频未播放也未推流。"
        }
    }
}
