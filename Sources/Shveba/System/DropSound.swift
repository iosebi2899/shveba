import AppKit

/// A water drop synthesized on the spot: a short sine whose pitch rises as the bubble closes.
enum DropSound {
    private static var playing: NSSound?

    /// One drop opens a break. Two rising drops close it, so you hear it while looking away.
    static func playStart() { play([(0, 620)]) }
    static func playEnd() { play([(0, 700), (0.17, 1050)]) }

    private static func play(_ drops: [(delay: Double, pitch: Double)]) {
        playing = NSSound(data: wav(drops))
        playing?.volume = 0.35
        playing?.play()
    }

    private static func wav(_ drops: [(delay: Double, pitch: Double)]) -> Data {
        let rate = 44_100.0
        var samples = [Double](repeating: 0, count: Int(rate * 0.9))
        for drop in drops {
            var phase = 0.0
            for i in Int(drop.delay * rate)..<samples.count {
                let t = Double(i) / rate - drop.delay
                phase += 2 * .pi * drop.pitch * (1 + 0.9 * (1 - exp(-t * 22))) / rate
                samples[i] += sin(phase) * exp(-t * 13) * min(1, t * 500) * 0.55
            }
        }
        var data = Data()
        func put<T: FixedWidthInteger>(_ value: T) { withUnsafeBytes(of: value.littleEndian) { data.append(contentsOf: $0) } }
        let bytes = UInt32(samples.count * 2)
        data.append(contentsOf: "RIFF".utf8); put(36 + bytes); data.append(contentsOf: "WAVEfmt ".utf8)
        put(UInt32(16)); put(UInt16(1)); put(UInt16(1)); put(UInt32(rate)); put(UInt32(rate * 2)); put(UInt16(2)); put(UInt16(16))
        data.append(contentsOf: "data".utf8); put(bytes)
        for sample in samples { put(Int16(max(-1, min(1, sample)) * 32_000)) }
        return data
    }
}
