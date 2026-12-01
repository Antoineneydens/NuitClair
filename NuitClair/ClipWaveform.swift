import AVFoundation

enum ClipWaveform {
    static func load(from url: URL) async throws -> [Float] {
        let work = Task.detached(priority: .utility) {
            try read(from: url)
        }
        return try await withTaskCancellationHandler {
            try await work.value
        } onCancel: {
            work.cancel()
        }
    }

    private static func read(from url: URL) throws -> [Float] {
        let file = try AVAudioFile(forReading: url, commonFormat: .pcmFormatFloat32, interleaved: false)
        let length = file.length
        guard length > 0,
              let buffer = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: 4_096)
        else { throw CocoaError(.fileReadCorruptFile) }

        let binCount = min(96, Int(length))
        var peaks = [Float](repeating: 0, count: binCount)
        var position: AVAudioFramePosition = 0
        while position < length {
            try Task.checkCancellation()
            try file.read(into: buffer)
            let count = Int(buffer.frameLength)
            guard count > 0, let channels = buffer.floatChannelData else { break }
            for frame in 0..<count {
                let bin = min(binCount - 1, Int(Double(position + Int64(frame)) / Double(length) * Double(binCount)))
                for channel in 0..<Int(buffer.format.channelCount) {
                    peaks[bin] = max(peaks[bin], abs(channels[channel][frame]))
                }
            }
            position += Int64(count)
        }
        guard position > 0 else { throw CocoaError(.fileReadCorruptFile) }

        // Relative scaling keeps activity visible in quiet recordings.
        let reference = max(peaks.max() ?? 0, 0.000_01)
        return peaks.map { sqrt($0 / reference) }
    }
}
