//
//  EncoderInput.swift
//  StemFission
//
//  Created by David Sherlock on 2026.
//
//  What the network that listens is given: a mel spectrogram, and where in
//  time and pitch each piece of it lies.
//

import Accelerate

/// One chunk, as the encoder hears it.
package struct EncoderInput: Sendable {

    package static let sampleRate = 24_000
    package static let mels = 128
    /// Each token covers this many frames by this many mels.
    package static let patch = (frames: 4, mels: 16)
    package static let patchesPerStep = mels / patch.mels
    static let size = 1024
    static let hop = 240
    static let stepLength = patch.frames * hop

    /// How many steps, of four frames each, the audio lasts.
    package let steps: Int
    /// `[4 · steps, mels]`, scaled as in training.
    package let mel: [Float]
    /// How far each token's channels are turned, `[patchesPerStep · steps, headWidth / 2]`: half by its step, half by its mels.
    package let cosines: [Float]
    package let sines: [Float]
    /// For each of the separators' frames, the step before it and how far past that it is.
    package let positions: [(step: Int, share: Float)]
}

/// Makes ``EncoderInput``s.
package struct EncoderEar: Sendable {

    private let shape: EncoderShape
    private let resampler = Resampler.forEncoder()
    private let transform = ShortTimeTransform(size: EncoderInput.size, hop: EncoderInput.hop)
    private let filters: [Float]

    package init(_ shape: EncoderShape) {
        self.shape = shape
        filters = MelFilters.filters(bins: transform.bins, mels: EncoderInput.mels, sampleRate: Double(EncoderInput.sampleRate))
    }

    /// - Parameter chunk: Two channels at the separators' rate, up to eight seconds.
    package func callAsFunction(_ chunk: [[Float]]) -> EncoderInput {
        var mono = resampler(oneChannel(chunk))
        mono += [Float](repeating: 0, count: max(0, EncoderInput.stepLength - mono.count))
        let mel = logMel(mono)
        let steps = mel.count / EncoderInput.mels / EncoderInput.patch.frames
        let angles = Self.turns(steps: steps, headWidth: shape.width / shape.heads)
        return EncoderInput(
            steps: steps, mel: Array(mel.prefix(steps * EncoderInput.patch.frames * EncoderInput.mels)),
            cosines: angles.map { Float(cos($0)) }, sines: angles.map { Float(sin($0)) },
            positions: Self.positions(frames: Spectrogram.frames(startingIn: chunk[0].count), steps: steps))
    }

    private func oneChannel(_ chunk: [[Float]]) -> [Float] {
        guard shape.hearsLoudestChannel else { return vDSP.multiply(0.5, vDSP.add(chunk[0], chunk[1])) }
        return vDSP.sumOfSquares(chunk[1]) > vDSP.sumOfSquares(chunk[0]) ? chunk[1] : chunk[0]
    }

    /// `[frames, mels]`, scaled as in training.
    private func logMel(_ mono: [Float]) -> [Float] {
        let wide = ChunkPlan.mirrored(mono, by: (transform.size - transform.hop) / 2)
        let frames = transform.frames(in: wide.count), mels = EncoderInput.mels
        var real = [Float](repeating: 0, count: frames * transform.bins), imaginary = real
        transform.forward(wide, real: &real, imaginary: &imaginary)
        let magnitude = vForce.sqrt(vDSP.add(1e-9, vDSP.add(vDSP.square(real), vDSP.square(imaginary))))
        var mel = [Float](repeating: 0, count: frames * mels)
        vDSP_mmul(magnitude, 1, filters, 1, &mel, 1, vDSP_Length(frames), vDSP_Length(mels), vDSP_Length(transform.bins))
        let logarithm = vForce.log(vDSP.threshold(mel, to: 1e-5, with: .clampToThreshold))
        return vDSP.divide(vDSP.add(4.089994845986366, logarithm), 2.0242277159094813)
    }

    /// `[patchesPerStep · steps, headWidth / 2]`
    private static func turns(steps: Int, headWidth: Int) -> [Double] {
        func line(_ count: Int) -> [Double] { (0..<count).map { count == 1 ? -1 : -1 + 2 * Double($0) / Double(count - 1) } }
        let quarter = headWidth / 4
        let speeds = (0..<quarter).map { Double.pi * pow(2, log2(112) * Double($0) / Double(quarter - 1)) }
        let marks = line(EncoderInput.patchesPerStep)
        return line(steps).flatMap { step in
            marks.flatMap { mark in speeds.map { step * $0 } + speeds.map { mark * $0 } }
        }
    }

    private static func positions(frames: Int, steps: Int) -> [(step: Int, share: Float)] {
        (0..<frames).map { frame in
            let sample = Double(frame * Spectrogram.hop) / Double(Spectrogram.sampleRate) * Double(EncoderInput.sampleRate)
            let position = min(Double(steps - 1), max(0, (sample - Double(EncoderInput.stepLength - 1) / 2) / Double(EncoderInput.stepLength)))
            return (Int(position), Float(position - position.rounded(.down)))
        }
    }
}
