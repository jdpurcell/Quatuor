//
//  SpectralLayers.swift
//  StemFission
//
//  Created by David Sherlock on 2026.
//
//  Between the 1,025 frequencies of a frame and the few band tokens that stand
//  for them.
//

import MLX
import StemFission

/// Learned questions asked of a frame's frequencies, or of its bands.
private struct SpectralAttention {
    /// Frames worked on at once. They do not see each other here, so this
    /// changes how much memory is needed and nothing else.
    static let slice = 100

    let heads: Int
    let queries: MLXArray
    let bias: MLXArray
    let norm: RootMeanSquare
    let keyValue: Dense
    let output: Dense
    let feedNorm: RootMeanSquare
    let feedIn: Dense
    let feedOut: Dense

    init(_ scope: WeightScope, width: Int, heads: Int, queries count: Int, keys: Int) throws {
        self.heads = heads
        queries = try scope.tensor("queries", heads, count, width / heads)
        bias = try scope.tensor("bias", heads, count, keys)
        norm = try RootMeanSquare(scope["norm"], width, eps: 1e-6)
        keyValue = try Dense(scope["key_value"], width, 2 * width, bias: false)
        output = try Dense(scope["out"], width, width, bias: false)
        feedNorm = try RootMeanSquare(scope["feed_forward_norm"], width, eps: 1e-6)
        feedIn = try Dense(scope["feed_forward_in"], width, 4 * width)
        feedOut = try Dense(scope["feed_forward_out"], 2 * width, width)
    }

    /// `[frames, keys, width]` to `[frames, queries, width]`.
    func callAsFunction(_ x: MLXArray) -> MLXArray {
        let parts = stride(from: 0, to: x.dim(0), by: Self.slice).map { start in
            let part = answer(x[start..<min(start + Self.slice, x.dim(0))])
            eval(part)
            return part
        }
        return concatenated(parts, axis: 0)
    }

    private func answer(_ x: MLXArray) -> MLXArray {
        let (frames, keys, width) = (x.dim(0), x.dim(1), x.dim(2))
        let parts = keyValue(norm(x)).reshaped(frames, keys, heads, 2, width / heads).transposed(3, 0, 2, 1, 4)
        let asked = broadcast(queries, to: [frames] + queries.shape)
        let seen = scaledDotProductAttention(queries: asked, keys: parts[0], values: parts[1],
                                             scale: 1 / Float(width / heads).squareRoot(), mask: bias)
        let y = output(seen.transposed(0, 2, 1, 3).reshaped(frames, queries.dim(1), width))
        let halves = feedIn(feedNorm(y)).split(parts: 2, axis: -1)
        return y + feedOut(halves[0] * silu(halves[1]))
    }
}

/// A spectrogram's frequencies into bands.
struct SpectralEncoder {
    private let input: PictureConvolution
    private let normIn: RootMeanSquare
    private let attention: SpectralAttention
    private let output: PictureConvolution
    private let normOut: RootMeanSquare

    init(_ scope: WeightScope, shape: SeparatorShape, channels: Int) throws {
        let width = shape.spectralWidth
        input = try PictureConvolution(scope["conv_in"], channels, width)
        normIn = try RootMeanSquare(scope["norm_in"], width, eps: 1e-6)
        attention = try SpectralAttention(scope["attention"], width: width, heads: shape.spectralHeads,
                                          queries: shape.bands, keys: Spectrogram.bins)
        output = try PictureConvolution(scope["conv_out"], width, shape.width)
        normOut = try RootMeanSquare(scope["norm_out"], shape.width, eps: 1e-6)
    }

    /// `[frames, frequencies, channels]` to `[frames, bands, width]`.
    func callAsFunction(_ spectrum: MLXArray) -> MLXArray {
        let x = attention(normIn(input(spectrum.expandedDimensions(axis: 0)))[0])
        return normOut(output(x.expandedDimensions(axis: 0)))[0]
    }
}

/// Bands back into a mask over a spectrogram's frequencies.
struct SpectralDecoder {
    private let input: PictureConvolution
    private let attention: SpectralAttention
    private let output: PictureConvolution

    init(_ scope: WeightScope, shape: SeparatorShape, channels: Int) throws {
        let width = shape.spectralWidth
        input = try PictureConvolution(scope["conv_in"], shape.width, width)
        attention = try SpectralAttention(scope["attention"], width: width, heads: shape.spectralHeads,
                                          queries: Spectrogram.bins, keys: shape.bands)
        output = try PictureConvolution(scope["conv_out"], width, channels)
    }

    /// `[frames, bands, width]` to `[frames, frequencies, channels]`.
    func callAsFunction(_ x: MLXArray) -> MLXArray {
        output(attention(input(x.expandedDimensions(axis: 0))[0]).expandedDimensions(axis: 0))[0]
    }
}
