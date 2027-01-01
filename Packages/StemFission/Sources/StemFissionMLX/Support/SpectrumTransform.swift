//
//  SpectrumTransform.swift
//  StemFission
//
//  Created by David Sherlock on 2026.
//
//  The spectrogram the separators work on, and the way back, on the GPU.
//

import Foundation
import MLX
import StemFission

/// Short-time Fourier transforms as PyTorch does them: centred, mirrored at the ends, periodic Hann window.
struct SpectrumTransform {

    private static let size = Spectrogram.size
    private static let hop = Spectrogram.hop

    private let window = SpectrumTransform.hann(size)

    /// `[n, samples]` to complex `[n, frames, bins]`.
    func callAsFunction(_ x: MLXArray) -> MLXArray {
        rfft(Self.frames(Self.mirrored(x, by: Self.size / 2), size: Self.size, hop: Self.hop) * window)
    }

    /// Complex `[n, frames, bins]` back to `[n, samples]`.
    func inverse(_ spectrum: MLXArray, samples: Int) -> MLXArray {
        let frames = spectrum.dim(1)
        let sum = Self.overlapped(irfft(spectrum, n: Self.size) * window)
        let weight = Self.overlapped(broadcast(window * window, to: [1, frames, Self.size]))
        let kept = Self.size / 2..<Self.size / 2 + samples
        return sum[0..., kept] / weight[0..., kept]
    }

    /// A periodic Hann window.
    private static func hann(_ size: Int) -> MLXArray {
        MLXArray((0..<size).map { Float(0.5 - 0.5 * cos(2 * Double.pi * Double($0) / Double(size))) })
    }

    /// `[n, samples]` cut into `[n, frames, size]`, `hop` apart.
    private static func frames(_ x: MLXArray, size: Int, hop: Int) -> MLXArray {
        let count = (x.dim(1) - size) / hop + 1
        let index = MLXArray(0..<Int32(count)).expandedDimensions(axis: 1) * Int32(hop) + MLXArray(0..<Int32(size))
        return x.take(index, axis: 1)
    }

    /// `[n, samples]` with `count` more each side, mirrored about the ends.
    static func mirrored(_ x: MLXArray, by count: Int) -> MLXArray {
        let last = x.dim(1) - 1
        let index = Array((1...count).reversed()) + Array(0...last) + (1...count).map { last - $0 }
        return x.take(MLXArray(index.map(Int32.init)), axis: 1)
    }

    /// Adds frames up where they overlap: each is cut into pieces one hop
    /// long, and the pieces that land on the same hop are summed.
    private static func overlapped(_ frames: MLXArray) -> MLXArray {
        let (n, count) = (frames.dim(0), frames.dim(1))
        let pieces = (size + hop - 1) / hop
        let cut = padded(frames, widths: [0, 0, [0, pieces * hop - size]]).reshaped(n, count, pieces, hop)
        var sum = MLXArray.zeros([n, count + pieces - 1, hop])
        for piece in 0..<pieces {
            sum = sum + padded(cut[0..., 0..., piece], widths: [0, [piece, pieces - 1 - piece], 0])
        }
        return sum.reshaped(n, -1)
    }
}
