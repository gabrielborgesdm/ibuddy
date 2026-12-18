internal import AVFAudio

/// How loud the microphone is, for the level meter.
enum AudioLevel {
    /// The loudness of a buffer from 0 to 1, on a scale where speech sits in the upper half.
    ///
    /// Silence and anything quieter than -50 dB is 0, and -10 dB or louder is 1.
    static func of(_ buffer: AVAudioPCMBuffer) -> Float {
        guard let samples = buffer.floatChannelData?[0], buffer.frameLength > 0 else { return 0 }
        var sum: Float = 0
        for index in 0..<Int(buffer.frameLength) { sum += samples[index] * samples[index] }
        let rms = (sum / Float(buffer.frameLength)).squareRoot()
        guard rms > 0 else { return 0 }
        let decibels = 20 * log10(rms)
        return min(max((decibels + 50) / 40, 0), 1)
    }
}
