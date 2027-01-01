//
//  Resampler.swift
//  StemFission
//
//  Created by David Sherlock on 2026.
//
//  Windowed-sinc resampling with torchaudio's arithmetic, so the networks hear
//  exactly what they were trained on.
//

import Accelerate

struct Resampler: Sendable {

    /// The window over the sinc.
    enum Window {
        case hann
        case kaiser(beta: Double)
    }

    /// The filter for one of the output samples that fall within `from` input samples.
    private struct Phase {
        /// Where its first tap lands, counted from `half` samples before.
        let start: Int
        let taps: [Float]
    }

    let from: Int
    let to: Int
    private let half: Int
    private let phases: [Phase]

    /// - Parameters:
    ///   - zeros: How many of the sinc's zero crossings are kept each side.
    ///   - rolloff: Where the filter cuts, as a part of the lower Nyquist frequency.
    init(from source: Int, to target: Int, zeros: Int, rolloff: Double, window: Window) {
        let divisor = Self.commonDivisor(source, target)
        let (from, to) = (source / divisor, target / divisor), zeros = Double(zeros)
        let base = Double(min(from, to)) * rolloff
        let half = Int((zeros * Double(from) / base).rounded(.up))
        phases = (0..<to).map { phase in
            let taps = (-half..<half + from).map { i -> Float? in
                let t = (Double(i) / Double(from) - Double(phase) / Double(to)) * base
                // Past its last zero crossing the filter is nothing, and is left out.
                guard abs(t) < zeros else { return nil }
                let shape = switch window {
                case .hann: pow(cos(t * .pi / zeros / 2), 2)
                case .kaiser(let beta): Self.bessel(beta * (1 - (t / zeros) * (t / zeros)).squareRoot()) / Self.bessel(beta)
                }
                let sinc = t == 0 ? 1 : sin(t * .pi) / (t * .pi)
                return Float(sinc * shape * base / Double(from))
            }
            return Phase(start: taps.firstIndex { $0 != nil } ?? 0, taps: taps.compactMap { $0 })
        }
        (self.from, self.to, self.half) = (from, to, half)
    }

    /// What the encoder hears through.
    static func forEncoder() -> Resampler {
        Resampler(from: Spectrogram.sampleRate, to: EncoderInput.sampleRate, zeros: 6, rolloff: 0.99, window: .hann)
    }

    /// To and from a song's own rate.
    static func forSongs(from source: Int, to target: Int) -> Resampler {
        Resampler(from: source, to: target, zeros: 64, rolloff: 0.95, window: .kaiser(beta: 14.77))
    }

    /// The same sound at the new rate.
    func callAsFunction(_ samples: [Float]) -> [Float] {
        let steps = samples.count / from + 1
        let wide = [Float](repeating: 0, count: half) + samples + [Float](repeating: 0, count: half + from)
        // Every phase in turn, then the phases dealt out into time order.
        var byPhase = [Float](repeating: 0, count: to * steps), out = byPhase
        wide.withUnsafeBufferPointer { wide in
            byPhase.withUnsafeMutableBufferPointer { byPhase in
                for (index, phase) in phases.enumerated() {
                    vDSP_desamp(wide.baseAddress! + phase.start, from, phase.taps, byPhase.baseAddress! + index * steps,
                                vDSP_Length(steps), vDSP_Length(phase.taps.count))
                }
            }
        }
        vDSP_mtrans(byPhase, 1, &out, 1, vDSP_Length(steps), vDSP_Length(to))
        return Array(out.prefix((to * samples.count + from - 1) / from))
    }

    /// The modified Bessel function of order zero.
    private static func bessel(_ x: Double) -> Double {
        var sum = 1.0, term = 1.0, k = 1.0
        while term > sum * 1e-17 {
            term *= (x / 2 / k) * (x / 2 / k)
            sum += term
            k += 1
        }
        return sum
    }

    private static func commonDivisor(_ a: Int, _ b: Int) -> Int { b == 0 ? a : commonDivisor(b, a % b) }
}
