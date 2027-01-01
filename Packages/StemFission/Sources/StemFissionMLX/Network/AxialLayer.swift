//
//  AxialLayer.swift
//  StemFission
//
//  Created by David Sherlock on 2026.
//

import MLX
import StemFission

/// Tokens look along time, then across the bands.
struct AxialLayer {
    private let time: Block
    private let band: Block

    init(_ scope: WeightScope, shape: SeparatorShape) throws {
        time = try Block(scope["time"], shape: shape, hasConvolution: shape.hasConvolution, biasLength: nil)
        band = try Block(scope["band"], shape: shape, hasConvolution: false, biasLength: shape.hasBandBias ? shape.bands : nil)
    }

    /// `[frames, bands, width]` in and out.
    func callAsFunction(_ x: MLXArray) -> MLXArray { band(time(x.transposed(1, 0, 2)).transposed(1, 0, 2)) }

    /// Attention, a convolution in some models, and a feed-forward layer.
    private struct Block {
        let attention: Attention
        let convolution: GatedConvolution?
        let feedNorm: RootMeanSquare
        let feedIn: Dense
        let feedOut: Dense
        let norm: RootMeanSquare

        init(_ scope: WeightScope, shape: SeparatorShape, hasConvolution: Bool, biasLength: Int?) throws {
            let width = shape.width, feed = scope["feed_forward"]
            attention = try Attention(scope["attention"], shape: shape, biasLength: biasLength)
            convolution = hasConvolution ? try GatedConvolution(scope["conv"], width) : nil
            feedNorm = try RootMeanSquare(feed[0], width)
            feedIn = try Dense(feed[1], width, 4 * width)
            feedOut = try Dense(feed[3], 4 * width, width)
            norm = try RootMeanSquare(scope["norm"], width)
        }

        func callAsFunction(_ x: MLXArray) -> MLXArray {
            var x = x + attention(x)
            if let convolution { x = x + convolution(x) }
            return norm(x + feedOut(gelu(feedIn(feedNorm(x)))))
        }
    }

    /// Self-attention with rotary positions, and a gate on what each head says.
    private struct Attention {
        static let headWidth = 64
        let heads: Int
        let norm: RootMeanSquare
        let inputs: Dense
        let gate: Dense
        let output: Dense
        let valueGain: MLXArray?
        let bias: MLXArray?

        init(_ scope: WeightScope, shape: SeparatorShape, biasLength: Int?) throws {
            let heads = shape.heads
            self.heads = heads
            norm = try RootMeanSquare(scope["norm"], shape.width)
            inputs = try Dense(scope["qkv"], shape.width, 3 * heads * Self.headWidth, bias: false)
            gate = try Dense(scope["gate"], shape.width, heads)
            output = try Dense(scope["out"], heads * Self.headWidth, shape.width, bias: false)
            valueGain = shape.hasValueGain ? try scope.tensor("value_gain", heads, 1, 1) : nil
            bias = try biasLength.map { try scope.tensor("bias", heads, $0, $0) }
        }

        func callAsFunction(_ x: MLXArray) -> MLXArray {
            let (n, length) = (x.dim(0), x.dim(1)), x = norm(x)
            let parts = inputs(x).reshaped(n, length, 3, heads, Self.headWidth).transposed(2, 0, 3, 1, 4)
            func turned(_ x: MLXArray) -> MLXArray {
                RoPE(x, dimensions: Self.headWidth, traditional: true, base: 10_000, scale: 1, offset: 0)
            }
            var seen = scaledDotProductAttention(queries: turned(parts[0]), keys: turned(parts[1]), values: parts[2],
                                                 scale: 1 / Float(Self.headWidth).squareRoot(), mask: bias)
            if let valueGain { seen = seen + valueGain * parts[2] }
            let gated = seen.transposed(0, 2, 1, 3) * sigmoid(gate(x)).expandedDimensions(axis: -1)
            return output(gated.reshaped(n, length, -1))
        }
    }

    /// A convolution along the sequence between two dense layers.
    private struct GatedConvolution {
        let normIn: RootMeanSquare
        let input: Dense
        let convolution: ChannelConvolution
        let normOut: RootMeanSquare
        let output: Dense

        init(_ scope: WeightScope, _ width: Int) throws {
            normIn = try RootMeanSquare(scope["norm_in"], width)
            input = try Dense(scope["proj_in"], width, 2 * width)
            convolution = try ChannelConvolution(scope["conv"], width, kernel: 9)
            normOut = try RootMeanSquare(scope["norm_out"], width)
            output = try Dense(scope["proj_out"], width, width)
        }

        func callAsFunction(_ x: MLXArray) -> MLXArray {
            let halves = input(normIn(x)).split(parts: 2, axis: -1)
            return output(silu(normOut(convolution(halves[0] * sigmoid(halves[1])))))
        }
    }
}
