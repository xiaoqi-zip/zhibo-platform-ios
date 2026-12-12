import CoreMedia
import Foundation

enum SampleBufferTiming {
    static func retime(_ sampleBuffer: CMSampleBuffer, presentationTimeStamp: CMTime) -> CMSampleBuffer? {
        var timing = CMSampleTimingInfo(
            duration: sampleBuffer.duration,
            presentationTimeStamp: presentationTimeStamp,
            decodeTimeStamp: .invalid
        )
        var output: CMSampleBuffer?
        let status = CMSampleBufferCreateCopyWithNewTiming(
            allocator: kCFAllocatorDefault,
            sampleBuffer: sampleBuffer,
            timingInfoEntries: 1,
            timingInfoArray: &timing,
            sampleBufferOut: &output
        )
        return status == noErr ? output : nil
    }
}
